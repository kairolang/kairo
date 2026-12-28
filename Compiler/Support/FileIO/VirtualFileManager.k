/// --- The Kairo Project ---------- Support/FileIO/VirtualFileManager.k --- ///
///
///   VirtualFileManager: maps files into segments and resolves addresses.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/StringMap.h"

import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Memory::MappedFileBuffer::MappedFileBuffer
import Support::Ascii::string_from_ref
import Support::FileIO::Path::Path
import Support::Limits::U32_MAX
import std

/// abstraction layer for managing mapped files and memory segments.
///
/// `VirtualFileManager` provides a unified interface for handling memory-mapped
/// file regions used across the kairo compiler. it manages segmentation of large
/// files into 4 gb chunks, tracks their virtual identifiers, and provides lookup
/// utilities for translating between memory addresses, offsets, and `SourceLocation`s.
///
/// each file loaded through `register_file()` is split into one or more **segments**
/// (depending on file size). each segment maintains its own offset and mapping
/// through `MappedFileBuffer`. the class guarantees deterministic cleanup and
/// o(1) lookups by file id.
///
/// typical consumers include:
///   - `SourceManager` for source indexing and diagnostics
///   - `SourceLineTable` for line/column mapping
///   - compiler passes that require byte-level file access
///
/// The manager does not synchronize concurrent access; external locking
/// or isolation is required if used across threads.

/// manages memory-mapped source files and derived virtual segments.
///
/// handles file registration, segment mapping, pointer resolution, and translation
/// between raw offsets and `SourceLocation`s. the file manager abstracts low-level
/// i/o from compiler subsystems while maintaining cache locality and consistent
/// id-based lookups.
pub class VirtualFileManager {
    /// Indexed by fid. INVARIANT: no task that can overlap a registration
    /// reads this, directly or through get_buffer()/get_loc()/resolve_loc().
    /// register_file/register_virtual push onto it under
    /// SourceManager::_load_mu, and a reader without that lock can index it
    /// mid-reallocation and see a null Segment.
    ///
    /// The line-index build is queued by load_file itself, so it always
    /// overlaps the next load: it never reads this, and is handed the bytes
    /// instead: a MemoryBuffer view resolved under the lock. That view stays
    /// valid because the Segment it points into is heap-owned and only
    /// evict()/invalidate()/reset() free or re-map it, each after the line
    /// table has drained its builds.
    ///
    /// Lex/parse workers DO read this, unlocked. They are safe only because
    /// every registration happens on the driver before the walk starts (the
    /// DepScanner preloads the import graph); the walk's own load_file calls
    /// are cache hits. A worker-side load that missed the cache would break
    /// that, and would need this read path locked.
    priv var _segments:   [unsafe *Self::Segment]
    priv var _page_table: [u32] ///< page index -> segment index, 0xFFFFFFFF = gap/invalid.

    /// Canonical path -> fid. THE authority on file identity.
    ///
    /// This belongs here, at the layer that owns the mapping, and not in
    /// SourceManager as a linear scan over its _files vector. That vector is
    /// indexed by fid and release() nulls entries in place, so the scan
    /// would skip released files and re-register them under a BRAND NEW fid,
    /// re-mmapping and re-indexing the whole import graph on every reparse
    /// while the fid space, page table and line table grew without bound.
    ///
    /// Identity outlives artifacts: releasing a file's tokens or AST must not
    /// change what fid its path resolves to. Only evict() removes an entry.
    ///
    /// Keyed on the spelling, so file_count() is the fid count. A second
    /// spelling of one file (a symlink, a symlinked directory on the way)
    /// finds its fid through _by_real instead.
    priv var _by_path: llvm::StringMap<u32> ///< absolute path -> fid; probed with the path's bytes, walked only for a set of paths (overlay_paths)

    /// real path -> fid, for a file first registered under a spelling with a
    /// symlink in it. Without it the entry `lib/builtin/module.k` (lib a
    /// symlink) and the builtin root's real `module.k` are two files: the
    /// library loads twice (S040E on every macro), and a class reached both
    /// ways is two types. Never iterated, never counted.
    priv var _by_real:     llvm::StringMap<u32>
    priv var _staged:      llvm::StringMap<u32> ///< absolute path -> slot of a staged buffer (stage_overlay)
    priv var _staged_data: [kairo::std::ConstPtr<u8>]
    priv var _staged_size: [u64]
    /// A buffer has stood for a file on disk (stage_overlay, bind_path,
    /// replace_bytes); never cleared. False in a compile from the disk.
    priv var _overlaid:      bool        = false
    priv var _diag:          *DiagEngine
    priv var _global_offset: u64         = 0
    priv var _next_fid:      u32         = 0

    /// The phase the _segments invariant above is about, made checkable:
    /// how many preprocessor walks are running (Preprocessor brackets
    /// WaveExecutor::run with begin_walk/end_walk). Registering or re-mapping
    /// while one runs is the race the invariant forbids: a worker indexing
    /// _segments mid-reallocation, so a debug build reports it at the
    /// offending call instead of as a rare null Segment somewhere else. A
    /// count, not a flag: the phases repeat (one walk per input, and a
    /// language server walks once per pass). Touched only in debug builds.
    priv var _walks: kairo::std::Atomic<u32> = kairo::std::Atomic<u32>(0)

    /// represents a single contiguous mapped file section.
    ///
    /// each `Segment` corresponds to one slice of a file, typically up to 4 gb
    /// in length. segments store metadata (path, offset, size) and own a
    /// `MappedFileBuffer` view of their region.
    class Segment {
        pub var fid:         u32              ///< unique file id for this segment.
        pub var path:        Path             ///< filesystem path to the file.
        pub var offset:      usize            ///< byte offset within the file.
        pub var size:        usize            ///< segment size in bytes.
        pub var buffer:      MappedFileBuffer ///< mapped region buffer.
        pub var global_base: u64              ///< cumulative offset in the global source space

        /// The _by_real key this segment holds, or empty: evict() must drop
        /// it with the segment, and the file may be gone by then.
        pub var real_key: string = ""

        /// The mapping this segment views. OWNED: a segment is the lifetime
        /// of its mapping, so evict() and invalidate() can replace or drop one
        /// file's bytes without touching any other.
        ///
        /// Null for virtual segments: register_virtual attaches a caller-owned
        /// buffer, so there is nothing here to free or reload.
        pub var parent: *MappedFileBuffer? = null

        /// Bytes of global address space held at global_base, >= size.
        ///
        /// Reserved with slack so an edit that changes a file's length can be
        /// re-mapped IN PLACE, keeping the same base. Without slack every save
        /// would have to take a fresh range and abandon the old one, and the
        /// 4GB space would drain at one file-length per keystroke.
        pub var reserved: u64 = 0

        /// Bumped on every invalidate. A SourceLocation is a raw offset into
        /// the global space with no room for a tag, so this is what lets a
        /// holder of a location captured before an edit find out that the
        /// bytes under it have been replaced.
        pub var generation: u32 = 0

        /// default constructor (invalid segment).
        fn Segment(self) {
            self.fid         = 0
            self.offset      = 0
            self.size        = 0
            self.path        = Path()
            self.global_base = 0
        }

        /// constructs a new segment with provided metadata.
        fn Segment(self, fid: u32, const path: Path, offset: usize, size: usize) {
            self.fid         = fid
            self.path        = path.copy()
            self.offset      = offset
            self.size        = size
            self.global_base = 0           // will be set by VirtualFileManager after creation
        }

        /// cleanup hook; closes the mapped region if valid.
        fn op finally (self) {
            if self.buffer.is_valid() {
                self.buffer.close()
            }

            // Owned since the parent moved into the segment; null for virtual
            // segments, where the bytes belong to the caller.
            if self.parent != &null {
                @destroy self.parent
                self.parent = &null
            }
        }

        /// converts segment info to human-readable string.
        pub fn op as (const self) -> string {
            return f"Segment(fid: {self.fid}, path: {self.path.full_path()}, offset: {self.offset}, size: {self.size}, buffer: {self.buffer})"
        }

        /// attaches a subregion of a parent buffer to this segment.
        ///
        /// ### Parameters
        /// - `parent`: base mapped file buffer.
        /// - `offset`: starting offset within parent.
        /// - `length`: number of bytes to map.
        fn attach(self, parent: *MappedFileBuffer, offset: usize, length: usize) {
            self.buffer.attach(parent, offset, length)
        }
    }


    /// lightweight view representing full file content.
    ///
    /// returned by `get_file_view()`, it exposes a raw pointer and size
    /// covering the entire mapped file.
    pub struct FileHandle {
        pub const data: unsafe *u8 = &null ///< pointer to file data.
        pub var   size: usize      = 0     ///< size of file data in bytes.
    }

    /// identifies a specific location within a mapped segment.
    pub struct SegmentResolve {
        pub var fid:    usize = 0 ///< segment file id.
        pub var offset: usize = 0 ///< byte offset within segment.
    }

    /// metadata summary for a registered file segment.
    struct SegmentInfo {
        pub var path:   Path  = Path() ///< filesystem path of the segment.
        var     offset: usize = 0      ///< byte offset within the file.
        pub var size:   usize = 0      ///< size of the segment in bytes.
    }

    /// a preprocessor walk starts: from here until end_walk(), lex
    /// workers read _segments unlocked. Debug builds only.
    pub fn begin_walk(self) {
        eval if !defined!(NDEBUG) {
            self._walks.fetch_add(1, kairo::std::MemoryOrder::acq_rel)
        }
    }

    /// the walk begin_walk() opened is over.
    pub fn end_walk(self) {
        eval if !defined!(NDEBUG) {
            self._walks.fetch_sub(1, kairo::std::MemoryOrder::acq_rel)
        }
    }

    /// reports `action`, which grows or re-maps _segments, if it runs
    /// while a walk reads them unlocked. Called only under
    /// `eval if !defined!(NDEBUG)`, so a release build never formats
    /// `what`.
    ///
    /// Re-mapping or dropping a file (invalidate, replace_bytes,
    /// evict, reset) is an ICE: those belong between passes and
    /// nothing is known to do one mid-walk. A registration is only
    /// logged (a warning, which a debug build keeps in the log and
    /// does not stream): the walk DOES register files today, when
    /// an import resolves to a file the dependency scan did not load
    /// (FileImportIndex::_resolve_greedy, e.g. the plain import of a
    /// sibling file that R068E reports), so an ICE would turn that
    /// diagnostic into a crash. Make it fatal once the walk stops
    /// registering.
    priv fn _check_not_walking(self, const action: string, const what: string, fatal: bool) {
        if self._walks.load(kairo::std::MemoryOrder::acquire) == 0 {
            return
        }

        var msg = f"VirtualFileManager::{action}({what}) during a preprocessor walk: lex workers read _segments unlocked, so nothing may register or re-map a file until the walk ends"
        if fatal {
            kairo::std::ice_fail(msg)
        }

        kairo::Logger::warn(kairo::Logger::Stage::Driver, msg)
    }

    /// default constructor.
    pub fn VirtualFileManager(self, diag_engine: *DiagEngine) {
        self._next_fid      = 0
        self._global_offset = 0
        self._diag          = diag_engine
    }

    // Move-only: the destructor destroys every segment, so a copy would destroy
    // them twice. The source is left with none.
    @move fn VirtualFileManager(self, other: Self) {
        self._segments      = std::move(other._segments)
        self._page_table    = other._page_table
        self._by_path       = std::move(other._by_path)
        self._by_real       = std::move(other._by_real)
        self._staged        = std::move(other._staged)
        self._staged_data   = other._staged_data
        self._staged_size   = other._staged_size
        self._diag          = other._diag
        self._global_offset = other._global_offset
        self._next_fid      = other._next_fid
        other._segments     = []
    }

    /// destructor; releases all mapped segments and parent buffers.
    fn op finally (self) {
        // Each segment frees its own mapping; there is no side list.
        for var seg: unsafe *Segment in self._segments {
            if seg != &null {
                @destroy unsafe (seg as *Segment)
            }
        }

        self._segments.clear()
    }

    /// registers a file for virtual management.
    ///
    /// memory-maps a file and splits it into 4 gb-aligned segments. each segment
    /// is assigned a unique file id and added to the manager.
    ///
    /// ### Parameters
    /// - `path`: file to map.
    ///
    /// ### Returns
    /// base file id assigned to the first segment.
    ///
    /// Warning: grows _segments, which may reallocate it. Nothing that can run
    /// concurrently with this may index _segments; workers receive
    /// the buffer instead. See the invariant there.
    pub fn register_file(self, const path: Path) -> u32 {
        var abs      = Path(path.full_path())
        var abs_full = abs.full_path()

        // Idempotent by path. A second register of a file already mapped hands
        // back the SAME fid rather than mapping it twice: see _by_path.
        var hit = self._by_path.find(kairo::sref(abs_full))
        if hit != self._by_path.end() {
            return hit->second
        }

        var real  = Path::real_path_of(abs_full.copy())
        var known = self._fid_for_real(abs_full, real)
        if known != u32::MAX {
            return known
        }

        // Past the cache hit: everything below grows _segments.
        eval if !defined!(NDEBUG) {
            self._check_not_walking("register_file", abs_full, false)
        }

        // A buffer staged for this path (stage_overlay) is what the path
        // holds: a segment like a mapped file's in every way but its bytes,
        // made HERE so the file gets the fid its place in the load order
        // gives it, as the disk's would.
        var ov = self._staged.find(kairo::sref(abs_full))
        if ov != self._staged.end() {
            var k     = ov->second as usize
            var osize = self._staged_size[k] as usize               // stage_overlay stored a usize
            var ores  = self._reserve_for(self._staged_size[k] + 1)
            if !self._fits_space(self._staged_size[k], ores) {
                self._diag->report(
                    DiagID::I102F,
                    f"cannot load '{abs_full}' ({osize}B): total source size would exceed the 4GB address space limit",
                ).emit()
                return u32::MAX
            }

            var ofid = self._next_fid
            self._next_fid += 1
            var unsafe *oseg = unsafe (@create Self::Segment(
                ofid,
                abs,
                0,
                osize,
            ) as unsafe *Self::Segment)

            oseg->reserved = ores
            self._align_global_offset()
            oseg->global_base = self._global_offset
            self._global_offset += ores
            var odata: kairo::std::ConstPtr<u8> = self._staged_data[k]
            oseg->buffer.attach_raw(unsafe (odata as unsafe *u8), osize)
            self._segments.push(oseg)
            self._map_pages(
                (self._segments.size() - 1) as u32,
                oseg->global_base,
                ores,
            )

            self._by_path[kairo::sref(abs_full)] = ofid
            self._note_real(oseg, abs_full, real)
            return ofid
        }

        var *parent = @create MappedFileBuffer()

        parent->load(&abs_full)

        if !parent->is_valid() {
            @destroy parent
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::register_file: failed to map {abs_full}",
            )

            self._diag->report(DiagID::I102F, f"failed to map '{abs_full}'").emit()
            return u32::MAX
        }

        var total    = parent->bytes().size()
        var reserved = self._reserve_for(total as u64)
        if !self._fits_space(total as u64, reserved) {
            @destroy parent
            self._diag->report(
                DiagID::I102F,
                f"cannot load '{abs_full}' ({total}B): total source size would exceed the 4GB address space limit",
            ).emit()
            return u32::MAX
        }

        var seg_fid = self._next_fid
        self._next_fid += 1

        var unsafe *seg = unsafe (@create Self::Segment(
            seg_fid,
            abs,
            0,
            total,
        ) as unsafe *Self::Segment)

        seg->parent   = parent   // segment owns its mapping from here
        seg->reserved = reserved

        self._align_global_offset()
        seg->global_base = self._global_offset
        self._global_offset += reserved
        seg->attach(parent, 0, total)
        self._segments.push(seg)

        // Map the whole RESERVED span, not just the current bytes: an edit that
        // grows the file re-attaches in place, and the pages it grows into have
        // to already resolve to this segment.
        self._map_pages(
            (self._segments.size() - 1) as u32,
            seg->global_base,
            reserved,
        )

        self._by_path[kairo::sref(abs_full)] = seg_fid
        self._note_real(seg, abs_full, real)
        return seg_fid
    }

    /// fid of a file registered under another spelling of `abs_full`, or
    /// u32::MAX. `real` is abs_full with its symlinks resolved (abs_full
    /// itself when it has none or does not exist).
    priv fn _fid_for_real(self, const abs_full: string, const real: string) -> u32 {
        if real != abs_full {
            var hit = self._by_path.find(kairo::sref(real))
            if hit != self._by_path.end() {
                return hit->second
            }
        }

        // Checked even when abs_full is already real: the file may have
        // been registered first through a symlink.
        var rh = self._by_real.find(kairo::sref(real))
        if rh != self._by_real.end() {
            return rh->second
        }

        return u32::MAX
    }

    /// Records `seg` under its real path when it was registered under
    /// another spelling, so _fid_for_real finds it from either side.
    priv fn _note_real(self,
                       seg:            unsafe *Self::Segment,
                       const abs_full: string,
                       const real:     string) {
        if real != abs_full {
            self._by_real[kairo::sref(real)] = seg->fid
            seg->real_key                    = real.copy()
        }
    }

    /// the bytes register_file gives `path` when it is first
    /// loaded, instead of mapping the disk: an unsaved buffer that
    /// does not change the order files get their ids in (bind_path
    /// over register_virtual mints the id at once, ahead of every
    /// file loaded after it).
    ///
    /// `data` is NOT copied. Import resolution still probes the
    /// disk for existence.
    pub fn stage_overlay(self, const path: Path, data: kairo::std::ConstPtr<u8>, size: usize) {
        var abs_full = Path(path.full_path()).full_path()
        self._overlaid                      = true
        self._staged[kairo::sref(abs_full)] = (self._staged_data.size() as u32)
        self._staged_data.push(data)
        self._staged_size.push(size as u64)
    }

    /// Some path may have an unsaved buffer. False answers overlay_bytes for
    /// every path without resolving one, several system calls each.
    pub fn has_overlays(self) -> bool {
        return self._overlaid
    }

    /// Every path overlay_bytes may answer for, in no particular order.
    pub fn overlay_paths(self) -> [string] {
        var out: [string]
        for *staged in self._staged {
            out.push(string_from_ref(staged->getKey()))
        }

        for *bound in self._by_path {
            if self.is_virtual(bound->second) {
                out.push(string_from_ref(bound->getKey()))
            }
        }

        return out
    }

    /// The bytes of an unsaved buffer standing for `path`: its caller-owned
    /// segment once loaded (the text the compile reads), else the buffer
    /// staged for it (stage_overlay). False when `path` has neither: the
    /// disk's bytes are the file.
    pub fn overlay_bytes(self,
                         const path:  Path,
                         @inout data: kairo::std::ConstPtr<u8>,
                         @inout size: usize) -> bool {
        var abs_full = Path(path.full_path()).full_path()
        var hit      = self._by_path.find(kairo::sref(abs_full))
        if hit != self._by_path.end() && self.is_virtual(hit->second) {
            var mem = self._segments[hit->second as usize]->buffer.bytes()
            data = mem.data()
            size = mem.size()
            return true
        }

        var ov = self._staged.find(kairo::sref(abs_full))
        if ov == self._staged.end() {
            return false
        }

        data = self._staged_data[ov->second as usize]
        size = self._staged_size[ov->second as usize] as usize
        return true
    }

    /// Address space to hold for a file of `total` bytes.
    ///
    /// 1.5x plus a 64KB floor, page-aligned. Slack is what makes an in-place
    /// re-map possible on save; the floor covers small files, where a
    /// proportional margin would be a few hundred bytes and every edit would
    /// spill. Cheap: the whole compiler tree is a few MB against a 4GB space.
    ///
    /// u64 so 1.5x of a file near 4GB cannot wrap a 32-bit usize before
    /// _fits_space sees it.
    priv fn _reserve_for(self, total: u64) -> u64 {
        var want = total + (total >> 1) + 64 * 1024
        return want + 0xFFF & ~(0xFFF as u64)
    }

    /// Can a file of `size` bytes, holding `reserved` bytes of global space
    /// from the next page boundary, get SourceLocations? Every raw location
    /// is a u32 (base + off + 1), so the reservation's end must stay
    /// <= U32_MAX. Compared in u64: `U32_MAX as usize` is usize::MAX on a
    /// 32-bit host, where a usize check could never fail and the sum wraps
    /// first.
    priv fn _fits_space(self, size: u64, reserved: u64) -> bool {
        var aligned = self._global_offset + 0xFFF & ~(0xFFF as u64)
        return size <= U32_MAX && aligned + reserved + 1 <= U32_MAX
    }

    /// registers a virtual (in-memory) file segment.
    ///
    /// creates a new segment that maps to the provided raw data buffer.
    /// useful for testing or synthetic source inputs.
    ///
    /// ### Parameters
    /// - `fake_path`: logical path to associate with the segment.
    /// - `data`: pointer to raw byte data.
    /// - `size`: size of the data buffer in bytes.
    ///
    /// ### Returns
    /// file id assigned to the new segment.
    pub fn register_virtual(self,
                            const fake_path: Path,
                            data:            kairo::std::ConstPtr<u8>,
                            size:            usize) -> u32 {
        eval if !defined!(NDEBUG) {
            self._check_not_walking(
                "register_virtual",
                fake_path.full_path(),
                false,
            )
        }

        var seg_fid = self._next_fid
        self._next_fid += 1
        var unsafe *seg = unsafe (@create Self::Segment(
            seg_fid,
            Path(fake_path.full_path()),
            0,
            size,
        ) as unsafe *Self::Segment)

        self._align_global_offset()
        seg->global_base = self._global_offset
        self._global_offset += (size as u64) + 1

        seg->buffer.attach_raw(unsafe (data as unsafe *u8), size)
        self._segments.push(seg)
        // size + 1: the END position (off == size) is a legal location, and
        // for a zero-byte segment it is the only one. Mapping `size` left an
        // empty virtual file with no pages at all, so its one location
        // resolved as a gap. The slot is already reserved (+1 above).
        self._map_pages(
            (self._segments.size() - 1) as u32,
            seg->global_base,
            (size as u64) + 1,
        )

        return seg_fid
    }

    /// retrieves the mapped buffer for a given file id.
    ///
    /// ### Returns
    /// pointer to `MappedFileBuffer`, or `&null` if invalid.
    pub fn get_buffer(self, fid: u32) -> *MappedFileBuffer? {
        if (fid as usize) >= self._segments.size() {
            return &null
        }

        if self._segments[fid as usize] == &null { // retired by evict()
            return &null
        }

        return &self._segments[fid as usize]->buffer
    }

    /// retrieves metadata about a segment.
    ///
    /// ### Returns
    /// path, offset, and size if valid; otherwise `<invalid>`.
    pub fn get_info(self, fid: u32) -> Self::SegmentInfo {
        if (fid as usize) >= self._segments.size() {
            return {
                .path:   Path("<invalid>", false),
                .offset: 0,
                .size:   0
            }
        }

        var unsafe *s = self._segments[fid as usize]
        if s == &null { // retired by evict()
            return {
                .path:   Path("<evicted>", false),
                .offset: 0,
                .size:   0
            }
        }

        return {
            .path:   s->path.copy(),
            .offset: s->offset,
            .size:   s->size
        }
    }

    /// returns a view of the entire file for a given base id.
    ///
    /// A segment holds its whole file (every segment starts at offset 0), so
    /// the view is the segment's own bytes. Other segments may carry the same
    /// path (two virtual buffers of one name, an overlay over a mapped file);
    /// their bytes are not this one's.
    pub fn get_file_view(self, base_fid: u32) -> Self::FileHandle {
        if (base_fid as usize) >= self._segments.size() {
            return Self::FileHandle { data: &null, size: 0 }
        }

        var unsafe *seg0 = self._segments[base_fid as usize]
        if seg0 == &null { // retired by evict()
            return Self::FileHandle { data: &null, size: 0 }
        }

        return Self::FileHandle {
            data: unsafe (seg0->buffer.bytes().data() as unsafe *u8),
            size: seg0->size,
        }
    }

    /// resolves a raw pointer into a file id and offset.
    ///
    /// finds which mapped segment the pointer belongs to, and computes its
    /// relative offset. aborts if pointer lies outside known regions.
    pub fn resolve_ptr(self, ptr: kairo::std::restrict_ptr<u8>) -> Self::SegmentResolve {
        for var seg: unsafe *Segment in self._segments {
            if seg == &null { // retired by evict()
                continue
            }

            var unsafe *base = seg->buffer.bytes().data()
            var unsafe *end  = base + seg->size

            if ptr >= base && ptr < end {
                var off: usize = ((ptr - base) as usize)

                return {
                    .fid:    ((seg->fid) as usize),
                    .offset: off
                }
            }
        }

        kairo::Logger::fatal(
            kairo::Logger::Stage::Driver,
            f"VirtualFileManager::resolve_ptr: ptr out of bounds across {self._segments.size()} segments",
        )

        kairo::std::ice_fail( // TODO: This needs to use the diagnostic system instead of crashing
            f"VirtualFileManager: Pointer {unsafe (ptr as unsafe *void)} out of bounds",
        )
    }

    /// converts a file id and offset into a `SourceLocation`.
    ///
    /// locates the corresponding segment and computes the encoded
    /// `SourceLocation` value.
    pub fn get_loc(self, fid: u32, off: usize) -> SourceLocation {
        if (fid as usize) >= self._segments.size() {
            kairo::Logger::fatal(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::get_loc: invalid fid={fid} off={off} seg_count={self._segments.size()}",
            )

            kairo::std::ice_fail(
                f"VirtualFileManager: Invalid fid/offset pair (fid: {fid}, off: {off})",
            )
        }

        var unsafe *seg = self._segments[fid as usize]
        if seg == &null {
            kairo::Logger::fatal(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::get_loc: fid={fid} was evicted",
            )

            kairo::std::ice_fail(
                f"VirtualFileManager: location requested for an evicted fid ({fid})",
            )
        }

        if off > seg->size {
            kairo::Logger::fatal(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::get_loc: off={off} exceeds segment size={seg->size} for fid={fid}",
            )

            kairo::std::ice_fail(
                f"VirtualFileManager: Offset out of segment bounds (fid: {fid}, off: {off})",
            )
        }

        var raw = seg->global_base + (off as u64) + 1

        if raw > U32_MAX {
            kairo::Logger::fatal(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::get_loc: global source space exceeded 4GB (raw={raw})",
            )

            kairo::std::ice_fail(
                "VirtualFileManager: SourceLocation address space exhausted (4GB u32 cap)",
            )
        }

        return SourceLocation::from_raw(raw as u32)
    }

    /// just a pointer should also return a source location
    pub fn get_loc(self, ptr: kairo::std::restrict_ptr<u8>) -> SourceLocation {
        var res = self.resolve_ptr(ptr)
        return self.get_loc(res.fid as u32, res.offset)
    }

    /// constructs a `SourceRange` covering a byte span.
    pub fn get_range(self, fid: u32, off: usize, len: usize) -> SourceRange {
        return SourceRange::from_bounds(
            self.get_loc(fid, off),
            self.get_loc(fid, off + len),
        )
    }


    /// resolves a SourceLocation -> file/offset pair.
    ///
    /// o(1) page-table lookup. segments are 4 kb-aligned in the global
    /// source space, so every page maps to exactly one segment or to a
    /// gap (0xFFFFFFFF). gap hits mean a corrupted/stale location and
    /// resolve as invalid.
    pub fn resolve_loc(self, loc: SourceLocation) -> Self::SegmentResolve {
        var id = (loc.raw() as usize)
        if id == 0 {
            return { .fid: usize::MAX, .offset: 0 }
        }

        id -= 1 // SourceLocation is 1-based

        var page = id >> 12
        if page >= self._page_table.size() {
            return { .fid: usize::MAX, .offset: 0 }
        }

        var seg_index = self._page_table[page]
        if seg_index == u32::MAX {
            return { .fid: usize::MAX, .offset: 0 }
        }

        var unsafe *seg = self._segments[seg_index as usize]
        if (id as u64) > seg->global_base + (seg->size as u64) { // was >=
            // location points into the alignment gap past this segment's end
            return { .fid: usize::MAX, .offset: 0 }
        }

        return {
            .fid:    ((seg->fid) as usize),
            .offset: ((id as u64) - seg->global_base) as usize // <= seg->size
        }
    }

    /// returns a human-readable dump of all managed segments.
    fn op as (self) -> string {
        var result = "VirtualFileManager(\n"
        result += "  _segments:\n"

        for var seg: unsafe *Segment in self._segments {
            if seg == &null {
                result += "    <evicted>\n"
                continue
            }

            result += f"    {*seg}\n"
        }

        result += ")"
        return result
    }

    /// resets the manager to initial state.
    ///
    /// destroys all segments and parent buffers, resets fid counter.
    /// used for test isolation.
    pub fn reset(self) {
        eval if !defined!(NDEBUG) {
            self._check_not_walking("reset", "", true)
        }

        kairo::Logger::debug(
            kairo::Logger::Stage::Driver,
            f"VirtualFileManager::reset: dropping {self._segments.size()} segments",
        )

        for var seg: unsafe *Segment in self._segments {
            if seg != &null {
                @destroy unsafe (seg as *Segment)
            }
        }

        self._segments.clear()

        self._next_fid = 0
        self._page_table.clear()
        self._by_path.clear()
        self._by_real.clear()
        self._global_offset = 0
    }

    /// fid for an already-registered path, or u32(-1).
    ///
    /// Lookup only: never maps. For callers that want to know
    /// whether a file is known without loading it.
    pub fn fid_for_path(self, const path: Path) -> u32 {
        var abs_full = Path(path.full_path()).full_path()
        var hit      = self._by_path.find(kairo::sref(abs_full))
        if hit == self._by_path.end() {
            return self._fid_for_real(
                abs_full,
                Path::real_path_of(abs_full.copy()),
            )
        }

        return hit->second
    }

    /// makes `path` resolve to `fid` from now on.
    ///
    /// The unsaved-buffer overlay: a tool registers an editor's
    /// bytes with register_virtual() under the file's REAL path, then
    /// binds the path here, so a later register_file() / load_file()
    /// of that path (the entry, or an import of it) gets the buffer
    /// instead of mapping the disk. Import resolution still probes
    /// the disk for existence, so the file must exist there; only its
    /// contents are replaced.
    ///
    /// Precondition: called before anything loads `path`. A path already mapped keeps
    /// its old fid in every structure that recorded it.
    pub fn bind_path(self, const path: Path, fid: u32) {
        var abs_full = Path(path.full_path()).full_path()
        self._by_path[kairo::sref(abs_full)] = fid
        self._overlaid                       = true
    }

    /// Registered files. Distinct paths mapped, not passes run.
    pub fn file_count(self) -> usize { // StringMap counts in unsigned
        return self._by_path.size() as usize
    }

    /// re-reads `fid` from disk, keeping its identity.
    ///
    /// The ONLY operation that legitimately changes a file's bytes.
    /// The fid, and with it every index keyed on it, survives: this
    /// is what makes a reparse cheap instead of a full re-registration
    /// of the import graph.
    ///
    ///          Re-maps IN PLACE while the new contents fit the reserved span,
    ///          so the global base does not move and no address space is
    ///          abandoned. A file that outgrows its reservation takes a fresh
    ///          range at the end and leaves a hole, bounded by how often a
    ///          file grows past 1.5x, not by how often it is saved.
    ///
    /// Warning: every SourceLocation into `fid` taken before this call now
    /// refers to replaced bytes. Check generation_of() to detect it.
    ///
    /// ### Returns
    /// false if `fid` is unknown, virtual (caller owns the bytes), or
    /// could not be re-mapped, in which case the OLD mapping is left
    /// intact rather than leaving the segment with nothing.
    pub fn invalidate(self, fid: u32) -> bool {
        eval if !defined!(NDEBUG) {
            self._check_not_walking("invalidate", f"fid={fid}", true)
        }

        if (fid as usize) >= self._segments.size() {
            return false
        }

        var unsafe *seg = self._segments[fid as usize]
        if seg == &null {
            return false
        }

        if seg->parent == &null { // virtual: not ours to reload
            return false
        }

        var abs_full = seg->path.full_path()

        // Load the replacement BEFORE dropping the old mapping: on a failed
        // re-read (file deleted mid-edit, transient I/O error) the segment
        // keeps working with stale-but-valid bytes.
        var *fresh = @create MappedFileBuffer()
        fresh->load(&abs_full)
        if !fresh->is_valid() {
            @destroy fresh
            kairo::Logger::warn(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::invalidate: re-map failed for {abs_full}; keeping previous contents",
            )

            return false
        }

        var total = fresh->bytes().size()

        if (total as u64) <= seg->reserved {
            if seg->parent != &null {
                @destroy unwrap!(seg->parent)
            }

            seg->parent = fresh
            seg->size   = total
            seg->attach(fresh, 0, total)
            seg->generation += 1
            kairo::Logger::debug(
                kairo::Logger::Stage::Driver,
                f"VirtualFileManager::invalidate: fid={fid} re-mapped in place ({total}B of {seg->reserved}B reserved)",
            )

            return true
        }

        // Outgrew its reservation. Take a new range; the old one becomes a hole.
        var reserved = self._reserve_for(total as u64)
        if !self._fits_space(total as u64, reserved) {
            @destroy fresh
            self._diag->report(
                DiagID::I102F,
                f"cannot re-map '{abs_full}' ({total}B): total source size would exceed the 4GB address space limit",
            ).emit()
            return false
        }

        self._unmap_pages(seg->global_base, seg->reserved)

        self._align_global_offset()
        seg->global_base = self._global_offset
        self._global_offset += reserved
        seg->reserved = reserved

        if seg->parent != &null {
            @destroy unwrap!(seg->parent)
        }

        seg->parent = fresh
        seg->size   = total
        seg->attach(fresh, 0, total)
        seg->generation += 1

        self._map_pages(fid, seg->global_base, reserved)
        kairo::Logger::debug(
            kairo::Logger::Stage::Driver,
            f"VirtualFileManager::invalidate: fid={fid} outgrew reservation, rebased to {seg->global_base}",
        )

        return true
    }

    /// `fid`'s bytes become a caller-owned buffer, keeping its
    /// identity: invalidate() for a file whose new text is an
    /// editor's buffer and not the disk's (Tooling/LiveCheck.k).
    ///
    /// A mapped segment gives up its mapping and becomes a virtual
    /// one; a virtual one changes its view. Either way the segment
    /// gets (or keeps) a RESERVED range with slack, as a mapped file
    /// has: a virtual segment is registered with exactly its size,
    /// and replacing its bytes at every keystroke would otherwise
    /// take a fresh range each time and drain the 4GB space.
    ///
    /// `data` is NOT copied: it must outlive every use of `fid`,
    /// or the next replace_bytes / invalidate of it.
    ///
    /// ### Returns
    /// false if `fid` is unknown or the address space is full (the
    /// old bytes are then kept).
    pub fn replace_bytes(self, fid: u32, data: kairo::std::ConstPtr<u8>, size: usize) -> bool {
        eval if !defined!(NDEBUG) {
            self._check_not_walking("replace_bytes", f"fid={fid}", true)
        }

        if (fid as usize) >= self._segments.size() {
            return false
        }

        var unsafe *seg = self._segments[fid as usize]
        if seg == &null {
            return false
        }

        self._overlaid = true

        // What the segment holds of the global space today: its
        // reservation, or (a virtual segment never re-mapped) its size and
        // the END position.
        var held = seg->reserved
        if held == 0 {
            held = (seg->size as u64) + 1
        }

        if seg->reserved == 0 || (size as u64) + 1 > seg->reserved {
            var reserved = self._reserve_for((size as u64) + 1)
            if !self._fits_space(size as u64, reserved) {
                return false
            }

            self._unmap_pages(seg->global_base, held)
            self._align_global_offset()
            seg->global_base = self._global_offset
            self._global_offset += reserved
            seg->reserved = reserved
            self._map_pages(fid, seg->global_base, reserved)
        }

        if seg->buffer.is_valid() && seg->parent != &null {
            seg->buffer.close()
        }

        if seg->parent != &null {
            @destroy unwrap!(seg->parent)
            seg->parent = &null
        }

        seg->size = size
        seg->buffer.attach_raw(unsafe (data as unsafe *u8), size)
        seg->generation += 1
        return true
    }

    /// Is `fid` a caller-owned buffer (register_virtual, replace_bytes)
    /// rather than a mapping of its path?
    pub fn is_virtual(self, fid: u32) -> bool {
        if (fid as usize) >= self._segments.size() || self._segments[fid as usize] == &null {
            return false
        }

        return self._segments[fid as usize]->parent == &null
    }

    /// drops `fid` entirely: mapping, address range, and identity.
    ///
    /// The rare path: a deleted file, or reclaiming under memory
    /// pressure. NOT what a reparse does; a reparse invalidates.
    ///
    ///          The fid is retired, not recycled. _segments is indexed by fid
    ///          so the slot has to stay, and handing the number out again would
    ///          let a SourceLocation captured against the old file resolve
    ///          silently into an unrelated one. Retiring costs a vector slot;
    ///          recycling costs correctness.
    ///
    /// ### Returns
    /// false if `fid` was not registered.
    pub fn evict(self, fid: u32) -> bool {
        eval if !defined!(NDEBUG) {
            self._check_not_walking("evict", f"fid={fid}", true)
        }

        if (fid as usize) >= self._segments.size() {
            return false
        }

        var unsafe *seg = self._segments[fid as usize]
        if seg == &null {
            return false
        }

        self._unmap_pages(seg->global_base, seg->reserved)
        self._by_path.erase(kairo::sref(seg->path.full_path()))
        if !seg->real_key.is_empty() {
            self._by_real.erase(kairo::sref(seg->real_key))
        }

        if seg != &null {
            @destroy unsafe (seg as *Segment)
        }

        self._segments[fid as usize] = &null // retired, never reissued
        return true
    }

    /// Times `fid` has been invalidated. See Segment::generation.
    pub fn generation_of(self, fid: u32) -> u32 {
        if (fid as usize) >= self._segments.size() {
            return 0
        }

        if self._segments[fid as usize] == &null {
            return 0
        }

        return self._segments[fid as usize]->generation
    }

    /// rounds _global_offset up to the next 4 KB page boundary.
    priv fn _align_global_offset(self) {
        self._global_offset = self._global_offset + 0xFFF & ~(0xFFF as u64)
    }

    /// maps the pages spanned by [base, base + len) to a segment index.
    ///
    /// grows the page table as needed. pages created by growth but not
    /// covered by any segment (alignment gaps) hold 0xFFFFFFFF and resolve
    /// as invalid.
    ///
    /// marks the pages spanned by [base, base + len) as unmapped.
    ///
    /// Inverse of _map_pages. Without this an evicted or rebased
    /// segment's pages keep resolving to its old index, so a stale
    /// SourceLocation reads a dead (or reused) segment instead of
    /// failing cleanly.
    priv fn _unmap_pages(self, base: u64, len: u64) {
        if len == 0 {
            return
        }

        var first_page = (base >> 12) as usize
        var last_page  = (base + len >> 12) as usize

        for p in (first_page)..(last_page + 1) {
            if p < self._page_table.size() {
                self._page_table[p] = u32::MAX
            }
        }
    }

    /// Page numbers narrow to usize exactly: the table already covers every
    /// page mapped before, and one segment moves the end by < 2^21 pages, so
    /// page 2^32 needs a ~2^32-entry table first, which a 32-bit address
    /// space cannot hold.
    priv fn _map_pages(self, seg_index: u32, base: u64, len: u64) {
        if len == 0 {
            return
        }

        var first_page = (base >> 12) as usize
        var last_page  = (base + len >> 12) as usize

        while self._page_table.size() <= last_page {
            self._page_table.push(u32::MAX)
        }

        for p in (first_page)..(last_page + 1) {
            self._page_table[p] = seg_index
        }
    }
}
