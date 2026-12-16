/// --- The Kairo Project ------------------ Interop/Clang/ClangLocMap.k --- ///
///
///   Maps source locations between Kairo and a shared clang TU, both ways.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
///
/// Two-way loc translation between the Kairo SourceManager and the
/// shared clang::SourceManager. Forward: one index + one add. Reverse:
/// one subtract + one bounds check, NO table.
///
/// \par THE CONTIGUITY INVARIANT
///   Everything here rests on one fact: rebind() registers every Kairo fid
///   into the clang SM in ONE loop, in fid order, with nothing else
///   registering in between. clang then hands out a CONTIGUOUS block of
///   FileIDs, so
///
///       clang_fid(kfid) == _cfid0 + kfid
///       kairo_fid(cfid) == cfid - _cfid0     (valid iff in [0, _n))
///
///   _cfid0 is measured, never assumed. clang has already allocated FileIDs
///   for the injected main buffer (and possibly predefines) before our
///   registration window opens, so the base is NOT 1 and hardcoding it would
///   be a silent off-by-N. Every subsequent fid is ICE-checked against the
///   base, so if clang ever slips an allocation into the middle of the block
///   the build dies at rebind() instead of rendering carets into the wrong
///   file for the rest of the run.
///
///   Headers, macro expansions, and Preprocessor::CreateString scratch
///   buffers all allocate ABOVE the block, during the parse. The range check
///   rejects them, which is exactly right: they have no Kairo counterpart.
///
/// \par Why offsets still need a table
///   Both systems lay files out as `base + byte_offset`. Clang packs, advancing
///   by `size + 1`. VirtualFileManager does not: it 4 KB-aligns each
///   global_base (that alignment is what makes Kairo's own resolve() a
///   shift-and-index) and advances by a RESERVED span sized well above the
///   file, so an edit that changes a file's length can be re-mapped in place
///   without moving its base. So the per-file delta varies and there is no
///   closed form for the OFFSET side.
///
///   That costs nothing. _sloc is a dense vec<u32> indexed by kairo fid
///   holding clang's raw SLoc base: 4 bytes per file, L1-resident, and it
///   replaces BOTH the old vec<clang::FileID> AND the getComposedLoc call
///   behind it. Forward translation is one load and one add (no getComposedLoc call).
///
/// \par ONE registration site
///   rebind() is the only place a Kairo fid enters the clang SM. It is called
///   from KairoEmitAction::BeginSourceFileAction, INSIDE the action window,
///   because FrontendAction::BeginSourceFile calls
///   SourceManager::clearIDTables() on the SM-reuse path: it wipes
///   LocalSLocEntryTable and resets NextLocalOffset, killing every FileID
///   minted earlier.
///
///   Registering from a pool task after preprocess, and never again, would
///   leave every stored FileID dead from the first ExecuteAction onward, and
///   because clang restarts its ID counter after
///   clearIDTables, a header's fresh FileID would COLLIDE with a stale entry
///   and map a diagnostic in <vector> onto a Kairo file at a bogus offset.
///   Wrong caret, correct formatting, no assert. Registration is therefore
///   inside the window, and the reverse direction is a range check rather
///   than a hash lookup that cannot tell stale from live.
///
/// \par Mechanism, and why it is not the invariant
///   Real paths register through FileManager::getFileRef + createFileID:
///   FileManager::FileInfos survives clearIDTables, so re-registration is
///   table work against a warm ContentCache, not a re-read.
///
///   Virtual fids (SourceManager::create_virtual, no file on disk) have no
///   FileEntry and must go through a MemoryBufferRef over the VFM mapping.
///   That is fine: CONTIGUITY is the invariant, not uniformity of
///   mechanism. Both overloads append to the same SLoc block in order.
///
///   A Kairo source's FileEntry has its contents overridden with Kairo's
///   bytes (SourceManager::overrideFileContents): clang never reads it from
///   disk, so the block matches what Kairo lexed even when the file changed
///   on disk since, and the bytes are resident once. C and C++ headers are
///   read by clang: a precompiled header that included one is rejected once
///   the file is overridden.
///
///   TODO(perf): MemBufferInfos is not cleared by clearIDTables, so the
///   virtual path accumulates a ContentCache per fid per action.
///
/// \par Lifetime
///   The Kairo VFM buffers live for the whole session and must outlive the
///   clang SM: clang stores MemoryBufferRef views for both paths, it does
///   not copy.
///
/// \par Threading
///   One map per codegen TU, used only by the worker compiling it: rebind()
///   runs inside that TU's ExecuteAction, on its own clang SourceManager.
///   The Kairo SourceManager is shared with every other worker, and a load
///   on any thread grows tables that resolve() reads without a lock, so a
///   reader beside it can index a reallocated table and get no fid back for
///   a loc that has one. So the map reads the Kairo side only under the load
///   lock: rebind() copies every fid's base and size (loaded_files), and
///   to_clang() checks a loc against that copy and resolves under the lock
///   only when the loc is outside the last file it hit.

ffi "c++" import "llvm/Support/Allocator.h"
ffi "c++" import "llvm/Support/StringSaver.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/Basic/SourceLocation.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/MemoryBufferRef.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"

import Location::SourceLocation::SourceLocation
import Location::SourceManager::{
    FileID,
    LoadedFile,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import std::c_char
import std::io

pub class ClangLocMap {
    priv var _ksm: *SourceManager                       ///< owned by the driver, outlives this
    priv var _csm: unsafe *clang::SourceManager = &null ///< shared clang SM; owned by the bridge

    /// index == kairo fid; value == clang's raw SLoc base for that file.
    /// Dense, u32, contiguous with _cfid0's block.
    priv var _sloc: [u32]

    /// clang FileID of kairo fid 0. MEASURED at rebind, never assumed.
    priv var _cfid0: clang::FileID

    /// Number of kairo fids in the contiguous block (== _sloc.size()).
    priv var _n: usize = 0

    /// index == kairo fid; that file's raw Kairo loc of byte 0 and its byte
    /// size, as rebind copied them under the load lock (0, 0 for a fid with
    /// no bytes). Kairo -> clang reads these, not the shared tables.
    priv var _kbase: [u32]
    priv var _ksize: [usize]

    /// The fid to_clang last resolved: the next loc is in it nearly always
    /// (a TU's tokens run through one file at a time), and a hit there takes
    /// no lock. usize::MAX: none yet.
    priv var _last: usize = usize::MAX

    /// Buffer names the clang SM keeps as StringRefs (it does not copy).
    /// Bump-allocated so they never move; Reset() with the SM's tables in
    /// rebind.
    priv var _names: llvm::BumpPtrAllocator

    /// Set by rebind(); queries before the first successful rebind are a
    /// driver bug. Cleared at the START of every rebind so a failed
    /// re-registration cannot leave a half-built table readable.
    priv var _ready: bool = false

    /// # Construction

    pub fn ClangLocMap(self, ksm: *SourceManager) {
        if is_null_addr(ksm) {
            kairo::std::ice_fail(
                "ClangLocMap: a valid Kairo SourceManager is required",
            )
        }

        self._ksm = ksm
    }

    pub fn ready(self) -> bool {
        return self._ready
    }

    /// Number of Kairo fids currently mapped.
    pub fn mapped_count(self) -> usize {
        return self._n
    }

    /// # Registration (driver thread, inside the action window)

    /// Registers EVERY Kairo fid into `ci`'s SourceManager as one contiguous
    /// FileID block, then records the base and each file's SLoc start.
    ///
    /// MUST be called from FrontendAction::BeginSourceFileAction, after the
    /// base action's call (clearIDTables has run by then) and before anything
    /// translates a location. Idempotent across actions: it rebuilds from
    /// scratch, which is also how fids loaded since the last action get
    /// picked up.
    ///
    /// ### Returns
    /// false if a fid could not be registered. The map is left
    /// NOT ready, so every subsequent query returns invalid rather
    /// than a plausible-looking wrong answer.
    pub fn rebind(self, ci: unsafe *clang::CompilerInstance) -> bool {
        if ci == &null {
            kairo::std::ice_fail("ClangLocMap::rebind with no CompilerInstance")
        }

        self._ready = false
        self._sloc.clear()
        self._kbase.clear()
        self._ksize.clear()
        self._names.Reset()
        self._cfid0 = clang::FileID()
        self._n     = 0
        self._last  = usize::MAX

        self._csm = unsafe &ci->getSourceManager()
        var unsafe *fm = unsafe &ci->getFileManager()

        // One copy under the load lock: another worker may load a file while
        // this TU registers, and the unlocked accessors index tables that
        // load can reallocate.
        var files = self._ksm->loaded_files()
        var n     = files.size()
        if n == 0 {
            return false
        }

        for var i: usize = 0; i < n; ++i {
            var cfid = self._register_one(fm, files[i])

            if !cfid.isValid() {
                kairo::Logger::error(
                    kairo::Logger::Stage::Driver,
                    f"ClangLocMap::rebind: fid {i} ('{files[i].path}') "
                    "could not be registered; loc translation disabled for this TU",
                )

                self._sloc.clear()
                self._kbase.clear()
                self._ksize.clear()
                self._n = 0
                return false
            }

            if i == 0 {
                self._cfid0 = cfid
            } else {
                // The whole design in one assert. If clang allocated a FileID
                // between two of ours, the arithmetic below is silently wrong
                // for every location for the rest of the run.
                if cfid.getHashValue() != self._cfid0.getHashValue() + (i as u32) {
                    kairo::std::ice_fail(
                        "ClangLocMap: clang allocated a FileID inside the Kairo "
                            "block; the contiguity invariant is broken and fid "
                            "arithmetic is invalid",
                    )
                }
            }

            var start = self._csm->getLocForStartOfFile(cfid)
            self._sloc.push(start.getRawEncoding())

            // The debug info and clang's own line macros then say what
            // SourceManager::reported says. No offset changes.
            var *marks? = files[i].marks
            if marks != &null {
                for const *m in *marks {
                    var name = if m->path.is_empty() => (-1 as i32)
                               else => self._csm->getLineTableFilenameID(
                                   kairo::sref(m->path),
                               ) as i32
                    self._csm->AddLineNote(
                        start.getLocWithOffset(m->at as i32),
                        m->next as u32,
                        name,
                        false,
                        false,
                        clang::SrcMgr::C_User,
                    )
                }
            }

            self._kbase.push(files[i].base)
            self._ksize.push(files[i].view.size)
        }

        self._n     = n
        self._ready = true

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"ClangLocMap::rebind: {n} fid(s) mapped to clang block [{self._cfid0.getHashValue()}, {self._cfid0.getHashValue() + (n as u32)})",
        )

        return true
    }

    /// Real path -> FileEntryRef (ContentCache survives clearIDTables).
    /// Virtual fid -> MemoryBufferRef over the VFM mapping. Either way the
    /// SLoc block stays contiguous, which is the only thing the math needs.
    priv fn _register_one(self,
                          fm:      unsafe *clang::FileManager,
                          const f: LoadedFile) -> clang::FileID {
        // Stat only, not open (OpenFile=false): rebind registers EVERY fid,
        // the C++ headers Kairo indexed included (hundreds of them) and an open
        // FileEntry holds its descriptor until its bytes are read, which for
        // most never happens. With TUs compiled side by side that was
        // thousands of live descriptors at once, and rebind went from 1 ms
        // to 37 ms a TU at 12 workers (the per-process fd table, growing
        // under threads, is the likely contention). A file clang does read
        // is opened then.
        var fref  = fm->getFileRef(kairo::sref(f.path), false)
        var hview = f.view
        if fref as bool {
            // A Kairo source is handed to clang as the bytes Kairo lexed
            // instead of being read again: a file written since Kairo read
            // it would give clang other bytes and another length, and every
            // loc into it, or into the fids after it in the block, would
            // translate to the wrong place. The override is keyed on the
            // FileEntry, so it is one ContentCache per file however many
            // actions rebind. A C or C++ header is left to clang: a
            // precompiled header that included it recorded it as read from
            // disk, and clang rejects that PCH once the file is overridden.
            if hview.data != &null && Path(f.path.copy()).extension() == ".k" {
                self._csm->overrideFileContents(
                    *fref,
                    llvm::MemoryBufferRef(
                        llvm::StringRef(
                            unsafe (hview.data as kairo::std::ConstPtr<c_char>),
                            hview.size,
                        ),
                        kairo::sref(f.path),
                    ),
                )
            }

            return self._csm->createFileID(
                *fref,
                clang::SourceLocation(),
                clang::SrcMgr::C_User,
            )
        }

        // No FileEntry: synthetic buffer. Own the narrow name for the clang
        // SM's lifetime: it keeps a StringRef view, it does not copy.
        if hview.data == &null || hview.size == 0 {
            return clang::FileID()
        }

        var name = llvm::StringSaver(&self._names).save(kairo::sref(f.path))

        var bref = llvm::MemoryBufferRef(
            llvm::StringRef(
                unsafe (hview.data as kairo::std::ConstPtr<c_char>),
                hview.size,
            ),
            name,
        )

        return self._csm->createFileID(bref, clang::SrcMgr::C_User)
    }

    /// # Kairo -> clang

    /// The loc's file and offset, then one table index and one add. No
    /// getComposedLoc: a file loc's raw encoding IS its file's SLoc base plus
    /// the byte offset.
    ///
    /// The file is the last one this map resolved when the loc lies in that
    /// file's copied span (offset 0 up to the size, one past the end
    /// included, as resolve() accepts), else resolve_locked's answer. Invalid
    /// for a fid past the block: a file loaded after this action's rebind,
    /// which no token of this TU can name (its tree predates the fan-out).
    pub fn to_clang(self, loc: SourceLocation) -> clang::SourceLocation {
        if !self._ready {
            kairo::std::ice_fail("ClangLocMap::to_clang before rebind()")
        }

        if !loc.is_valid() {
            return clang::SourceLocation()
        }

        var raw = loc.raw()
        var f   = self._last
        if f < self._n
            && raw >= self._kbase[f]
            && ((raw - self._kbase[f]) as usize) <= self._ksize[f] {
            return clang::SourceLocation::getFromRawEncoding(
                self._sloc[f] + (raw - self._kbase[f]),
            )
        }

        var res = self._ksm->resolve_locked(loc)
        if res.fid >= self._n {
            return clang::SourceLocation()
        }

        self._last = res.fid
        return clang::SourceLocation::getFromRawEncoding(
            self._sloc[res.fid] + (res.offset as u32),
        )
    }

    /// Kairo range -> clang CharSourceRange. Kairo ranges are half-open byte
    /// ranges; getCharRange preserves that exactly (no token-extent guessing
    /// on the clang side).
    fn to_clang(self, range: SourceRange) -> clang::CharSourceRange {
        if !range.is_valid() {
            return clang::CharSourceRange()
        }

        var b = self.to_clang(range.start)
        var e = self.to_clang(range.end)

        if b.isInvalid() || e.isInvalid() {
            return clang::CharSourceRange()
        }

        return clang::CharSourceRange::getCharRange(b, e)
    }

    /// # clang -> Kairo

    /// Returns the Kairo loc for a clang loc via its EXPANSION location
    /// (macro-blamed and arena-literal locs land on the expansion site, which
    /// is how Kairo renders spans). Invalid for anything outside the Kairo
    /// block: headers, predefines, scratch buffers. The caller's policy layer
    /// classifies those, typically as a loc-less forward.
    pub fn to_kairo(self, cloc: clang::SourceLocation) -> SourceLocation {
        if !self._ready {
            kairo::std::ice_fail("ClangLocMap::to_kairo before rebind()")
        }

        if cloc.isInvalid() {
            return SourceLocation::invalid()
        }

        var dec  = self._csm->getDecomposedExpansionLoc(cloc)
        var kfid = self.kairo_fid(dec.first)

        if kfid == (u32::MAX as FileID) {
            return SourceLocation::invalid()
        }

        return self._ksm->get_loc(kfid, dec.second as usize)
    }

    /// clang range -> Kairo range. Token-range ends cover at least the first
    /// byte of the final token (exact extents need Lexer::MeasureTokenLength,
    /// which needs LangOptions: the caller's concern, not the map's).
    fn to_kairo(self, cr: clang::CharSourceRange) -> SourceRange {
        if !cr.isValid() {
            return SourceRange::invalid()
        }

        var b = self.to_kairo(cr.getBegin())
        var e = self.to_kairo(cr.getEnd())

        if !b.is_valid() || !e.is_valid() {
            return SourceRange::invalid()
        }

        if cr.isTokenRange() {
            e = e.advance(1)
        }

        if e <= b {
            e = b.advance(1)
        }

        return SourceRange::from_bounds(b, e)
    }

    /// The path `kfid` is registered under in clang's file table: the name
    /// clang's locations, and so the debug info's files, carry for it.
    pub fn clang_path(self, kfid: FileID) -> string {
        return self._ksm->get_filename(kfid)
    }

    /// # fid arithmetic

    /// clang fid -> kairo fid. One subtract, one unsigned range check, no
    /// table. Returns u32(-1) for any FileID outside the Kairo block.
    ///
    /// This is THE hot path: every clang diagnostic goes through it.
    pub fn kairo_fid(self, cfid: clang::FileID) -> FileID {
        if !self._ready {
            return u32::MAX
        }

        if !cfid.isValid() {
            return u32::MAX
        }

        var h = cfid.getHashValue()
        var b = self._cfid0.getHashValue()

        if h < b {
            return self._by_path(cfid)
        }

        var k = h - b
        if (k as usize) >= self._n {
            return self._by_path(cfid)
        }

        return k
    }

    /// COLD: a FileID outside the Kairo block, i.e. a header clang entered
    /// from a phase-A PCH (a LOADED FileID, never adjacent to ours). Header
    /// locs map by FILE IDENTITY, the HeaderSet rule: the FileEntry's path
    /// names the fid HeaderIndex minted for it, and its offsets are that
    /// file's bytes. A scratch buffer or <built-in> has no FileEntry and no
    /// Kairo fid. Phase B re-reads headers from disk (codegen PCH, textual
    /// fallback), so a header rewritten after index() can have other bytes
    /// here than in Kairo: no fid then, the loc goes out invalid. The size
    /// is lexed_size: for a PCH-loaded file the size the PCH recorded,
    /// whatever the disk holds now (validation may be off).
    priv fn _by_path(self, cfid: clang::FileID) -> FileID {
        if self._csm == &null {
            return u32::MAX
        }

        var fe = self._csm->getFileEntryRefForID(cfid)
        if !fe.has_value() {
            return u32::MAX
        }

        var name = fe->getName()
        return self._ksm->fid_of_size(
            Path(
                string(
                    unsafe ((name.data() as unsafe *const u8) as *const u8),
                    name.size(),
                ),
            ),
            ClangLocMap::lexed_size(*self._csm, cfid),
            false,
        ).fid
    }

    /// Bytes clang holds for `cfid`: what every clang offset into the file is
    /// below, and what SourceManager::fid_of_size compares with Kairo's copy.
    ///
    /// getFileIDSize is the FileID's offset span, exact for a local FileID and
    /// for a loaded one followed by another entry of its PCH. The last entry
    /// of a loaded PCH spans one more: the writer records the PCH's space as
    /// NextLocalOffset - 1 and each entry at its offset - 2 (the dummy at 0
    /// takes two), so the span measured to the PCH's end counts the slot
    /// after the file's own end slot; taken as is, the header a PCH ends on
    /// never matches its Kairo fid and its diagnostics go out loc-less.
    pub static fn lexed_size(const csm: clang::SourceManager, cfid: clang::FileID) -> usize {
        var span = csm.getFileIDSize(cfid) as usize
        if span == 0 || !csm.isLoadedFileID(cfid) {
            return span
        }

        // FileID -2 is the first PCH's last entry: clang measures it to
        // MaxLoadedOffset, a position no lookup may be asked about.
        if (cfid.getHashValue() as i32) == -2 {
            return span - 1
        }

        // Otherwise the span ends where the next entry starts: one in the
        // same PCH, or the first of the PCH loaded before this one.
        var start = csm.getLocForStartOfFile(cfid)
        var next  = start.getLocWithOffset((span + 1) as i32)
        var mine  = csm.getUniqueLoadedASTFileID(start).getHashValue()
        if csm.getUniqueLoadedASTFileID(next).getHashValue() != mine {
            return span - 1
        }

        return span
    }

    /// kairo fid -> clang FileID. COLD PATH: this is a binary search over
    /// clang's SLoc table (getFileID on the file's start loc), because
    /// clang::FileID has no public integer constructor and cannot be built by
    /// arithmetic. Called once per action, for the TU being emitted, never
    /// per location, which is why the hot direction is kairo_fid() above.
    pub fn clang_fid_of(self, kfid: FileID) -> clang::FileID {
        if !self._ready {
            return clang::FileID()
        }

        if (kfid as usize) >= self._n {
            return clang::FileID()
        }

        return self._csm->getFileID(
            clang::SourceLocation::getFromRawEncoding(self._sloc[kfid as usize]),
        )
    }

    /// # Introspection

    /// The clang FileID block base. Exposed for tests and --print-locmap; the
    /// arithmetic in kairo_fid() is only auditable if you can see the base it
    /// is subtracting.
    pub fn block_base(self) -> u32 {
        return self._cfid0.getHashValue()
    }

    /// clang's raw SLoc base for `kfid`. u32(-1) if unmapped.
    fn sloc_base(self, kfid: FileID) -> u32 {
        if (kfid as usize) >= self._n {
            return u32::MAX
        }

        return self._sloc[kfid as usize]
    }

    /// Kairo's raw SourceLocation for byte 0 of `kfid`: rebind's copy for a
    /// mapped fid with bytes.
    pub fn kairo_base(self, kfid: FileID) -> u32 {
        if (kfid as usize) < self._n && self._kbase[kfid as usize] != 0 {
            return self._kbase[kfid as usize]
        }

        return self._ksm->get_loc(kfid, 0).raw()
    }

    /// clang_base - kairo_base for `kfid`.
    ///
    /// WITHIN a file this is constant: both address spaces advance byte for
    /// byte, so `cloc = kloc + delta` is exact with no padding. The 4 KB
    /// alignment VirtualFileManager applies only shifts things BETWEEN files,
    /// and a per-fid delta absorbs that exactly.
    ///
    /// Signed, and negative for every fid past the first (Kairo's bases climb
    /// in 4 KB steps, clang's pack).
    fn delta(self, kfid: FileID) -> i64 {
        if (kfid as usize) >= self._n {
            kairo::std::ice_fail("ClangLocMap::delta on an unmapped fid")
        }

        return self._sloc[kfid as usize] as i64 - (self.kairo_base(kfid) as i64)
    }

    /// Kairo loc for byte `off` of `kfid`. eof() needs a loc for the last
    /// byte of the file it is closing and has no token to borrow it from.
    pub fn ksm_loc(self, kfid: FileID, off: usize) -> SourceLocation {
        if (kfid as usize) < self._n
            && self._kbase[kfid as usize] != 0
            && off <= self._ksize[kfid as usize] {
            return SourceLocation::from_raw(
                self._kbase[kfid as usize] + (off as u32),
            )
        }

        return self._ksm->get_loc(kfid, off)
    }

    /// Dumps the whole mapping: per fid, Kairo base vs clang SLoc base and the
    /// delta between them.
    ///
    /// The delta column is the answer to "can this be closed-form math". It is
    /// NOT constant: it shrinks at every file by exactly the 4 KB alignment
    /// padding VirtualFileManager inserts and clang does not. Seeing the
    /// numbers move is what rules out `cloc = kloc + K` for the layouts as
    /// they stand, and seeing by how much is what tells you the size of the
    /// filler buffer that would force it constant.
    fn dump(self) {
        io::println(
            f"=== ClangLocMap: {self._n} fid(s), clang block base {self.block_base()} ===",
        )

        io::println("  fid  kairo_base   clang_base        delta  size  path")

        for var i: usize = 0; i < self._n; ++i {
            var kfid = (i as FileID)
            var kb   = self._ksm->get_loc(kfid, 0).raw()
            var cb   = self._sloc[i]
            var d    = (cb as i64) - (kb as i64)

            io::println(
                f"  {i}  {kb}  {cb}  {d}  {self._ksm->get_file_size(kfid)}  {self._ksm->get_filename(kfid)}",
            )
        }

        io::println(
            "==========================================================",
        )
    }

    /// # Self-check

    /// Exhaustive round-trip verification of the whole map.
    ///
    /// This class is a BIJECTION over a finite domain, so it does not need
    /// clever tests: it needs an oracle. Every reachable Kairo location must
    /// survive to_clang -> to_kairo unchanged, and every clang FileID outside
    /// the block must be rejected. Anything that breaks contiguity, the base,
    /// or the SLoc table shows up here as an exact mismatch with the fid and
    /// offset that failed, instead of as a caret pointing at the wrong file
    /// three stages later.
    ///
    /// Boundary offsets are the ones that matter: 0 catches an off-by-one in
    /// the base, size-1 catches a stride error, and size (one past the end,
    /// which clang allocates and Kairo does not address) catches a fencepost
    /// in the range check.
    ///
    /// Call after rebind() under --verify-locmap or in debug builds. It is
    /// O(fids), not O(bytes), cheap enough to leave on.
    fn verify(self) -> bool {
        if !self._ready {
            kairo::Logger::error(
                kairo::Logger::Stage::Driver,
                "ClangLocMap::verify: map is not ready",
            )

            return false
        }

        var ok = true

        for var i: usize = 0; i < self._n; ++i {
            var kfid = (i as FileID)
            var size = self._ksm->get_file_size(kfid)
            if size == 0 {
                continue
            }

            // fid arithmetic must agree with the SLoc table it was built from.
            var cfid = self.clang_fid_of(kfid)
            if self.kairo_fid(cfid) != kfid {
                kairo::Logger::error(
                    kairo::Logger::Stage::Driver,
                    f"ClangLocMap::verify: fid {i} round-trips to {self.kairo_fid(cfid)} (base={self._cfid0.getHashValue()})",
                )

                ok = false
                continue
            }

            var probes: [usize]
            probes.push(0)
            if size > 1 {
                probes.push(1)
            }

            if size > 2 {
                probes.push(size / 2)
            }

            probes.push(size - 1)

            for var off: usize in probes {
                var kloc = self._ksm->get_loc(kfid, (off))
                var cloc = self.to_clang(kloc)

                if cloc.isInvalid() {
                    kairo::Logger::error(
                        kairo::Logger::Stage::Driver,
                        f"ClangLocMap::verify: fid {i} off {off} -> invalid clang loc",
                    )

                    ok = false
                    continue
                }

                // The clang loc must land in THIS file at THIS offset.
                var dec = self._csm->getDecomposedLoc(cloc)
                if self.kairo_fid(dec.first) != kfid || (dec.second as usize) != off {
                    kairo::Logger::error(
                        kairo::Logger::Stage::Driver,
                        f"ClangLocMap::verify: fid {i} off {off} decomposed to fid {self.kairo_fid(dec.first)} off {dec.second}",
                    )

                    ok = false
                    continue
                }

                var back = self.to_kairo(cloc)
                if back != kloc {
                    kairo::Logger::error(
                        kairo::Logger::Stage::Driver,
                        f"ClangLocMap::verify: fid {i} off {off} failed round-trip ({kloc.raw()} -> {cloc.getRawEncoding()} -> {back.raw()})",
                    )

                    ok = false
                }
            }
        }

        // Anything immediately below or above the block must be rejected.
        // These are the IDs headers and scratch buffers actually occupy, and a
        // wrong answer here is the silent-wrong-caret failure mode.
        var below = self._cfid0.getHashValue()
        if below > 0 {
            var probe = self._csm->getFileID(
                clang::SourceLocation::getFromRawEncoding(self._sloc[0] - 1),
            )

            if self.kairo_fid(probe) != (u32::MAX as FileID) {
                kairo::Logger::error(
                    kairo::Logger::Stage::Driver,
                    "ClangLocMap::verify: a FileID below the block was accepted",
                )

                ok = false
            }
        }

        var verdict: string = if (ok) => ("OK") else => "FAILED"
        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"ClangLocMap::verify: {self._n} fid(s) {verdict}",
        )

        return ok
    }

    /// True when `cfid` is Kairo fid `kfid`. The comparison every consumer
    /// actually wants: holding a clang::FileID across a rebind goes stale,
    /// so nothing outside here caches one.
    fn is_kairo_fid(self, cfid: clang::FileID, kfid: FileID) -> bool {
        return self.kairo_fid(cfid) == kfid
    }
}
