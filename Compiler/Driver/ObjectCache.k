/// --- The Kairo Project ------------------------- Driver/ObjectCache.k --- ///
///
/// The incremental object cache, phase 1 (Spec/Incremental.md):
/// per Kairo TU, the object key O(m), the cache record each object
/// carries, and the content-addressed store under --cache-dir.
///
///   Phase 1 still parses and checks every file; what a hit skips is the
///   TU's codegen and clang. The key is computed from the stream the TU's
///   fill would hand clang (HashSink, CodegenJob::hash_stream), so it is
///   computed from the tree codegen renders, after every lowering and
///   inference, never from the source text.
///
///     O(m) = H(F, stream(m), headers(m), clang diagnostic words, PCH shape)
///
///   F, the toolchain fingerprint, is every part that comes from the
///   compiler and the options rather than the source: CACHE_SCHEMA, the
///   version core, the compiler's build id (objcache_build_id: one per
///   build, shared by every tool it made), clang's version, the target and
///   the cc1 words that can change an object, a file a word names by its
///   content. One F per run; its hash names the store directory, so a
///   different F never sees another's objects.
///
///   The store is --cache-dir's, else the per-user cache root's
///   (CompilerInstance::object_store_dir), so a plain build reuses the
///   library objects earlier builds stored. An entry is the object and a
///   trailer with its length and hash (objcache_entry_trailer), written to
///   a private temporary and renamed into place (publish_bytes): two runs
///   storing one entry at once each rename a whole entry, the last rename
///   wins, and a reader takes one or the other, never a mix. A hit
///   refreshes the entry's mtime, so gc ages an entry from its last use.
///
///   Every part is the TU's own, never the graph's (Compiler/Spec/
///   Incremental.md#shared-across-graphs): headers(m) is only the header
///   files m's stream can reach (tu_headers), F holds no tool-specific word,
///   and the stream itself is ordered and homed independently of the entry
///   (EmitPlan::set_file_ranks, assign_homes). So kairo, kcc, kfmt and kld,
///   built from one tree into one --cache-dir, reuse each other's objects.
///
///   An object is self-validating: its record (an SHF_EXCLUDE / no-load /
///   LNK_REMOVE section the linker drops, or a block of its own after the
///   module of a bitcode object) holds the key it was built
///   under, and a lookup accepts a file only when that key equals the one
///   it wants. The file name is a hint; a file with no record, another
///   schema's or a damaged one is a miss, never trusted.
///
///   What the Sema agreement pass found in a TU is known only after clang's
///   Sema, so it cannot be in the record. Such an object is stored as
///   `<key>.f.o` with its findings as text in `<key>.agree`
///   (Codegen/Backend/SemaAgreeReport.k), and served only when both are
///   whole: an object whose findings are lost is a miss, never an object
///   the pass had nothing to say about.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/StringSet.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::*
import API::LinkABI::{
    KAIRO_ABI_NUMBER,
    cache_record_abi_key,
    cache_record_magic,
}
import Codegen::Backend::SemaAgreeReport::agree_text_whole
import Driver::CacheFormat::{
    CACHE_SCHEMA,
    cache_dir_name,
    fingerprint_prefix,
    fingerprint_schema_key,
    fingerprint_version_key,
}
import Interop::Clang::ClangBackend::{
    ClangBackend,
    lto_bitcode,
}
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Native::ObjCache::{
    objcache_build_id,
    objcache_clang_version,
    objcache_entry_object,
    objcache_entry_trailer,
    objcache_file_hash,
    objcache_hash128,
    objcache_record,
    objcache_record_bytes,
}
import Native::Shims::kairo_version
import Support::Ascii::find
import Support::Escape::{
    CEscapeStyle,
    c_escape,
}
import Support::FileIO::AtomicFile::{
    is_leftover_temp,
    now_ns,
    publish_bytes,
    touch_now,
}
import Support::FileIO::RecordedPaths::RecordedPaths
import Support::Tuning::{
    CACHE_ENTRY_MAX_AGE_NS,
    CACHE_OBJECTS_MAX_BYTES,
    CACHE_PARTIAL_MAX_AGE_NS,
    CACHE_RECENT_STORE_NS,
}

/// One cache entry (a file, or a directory when `tree`), for the size
/// bound every cache applies through cache_evict_to_cap.
pub struct CacheEntryStat {
    pub var path:   string
    pub var at:     u64    = 0     ///< mtime: when it was last used (a runtime object: stored).
    pub var bytes:  u64    = 0
    pub var pinned: bool   = false ///< this run fetched or stored it: never evicted.
    pub var tree:   bool   = false ///< a directory: removed with remove_tree.
}

/// while `entries` (one cache's entries left after its age bound,
/// totalling `total` bytes) hold more than `cap`, removes the
/// oldest first, down to three quarters of `cap`. Never a pinned
/// entry, and never one stored in the last CACHE_RECENT_STORE_NS: a
/// parallel run's fresh generation.
///
/// Removing an entry cannot break a parallel build sharing the
/// cache: every reader copies an entry out, or finds it gone and
/// rebuilds it.
/// Orders by last use.
fn cache_entry_older(a: *const CacheEntryStat, b: *const CacheEntryStat) -> Ordering {
    return a->at <=> b->at
}

pub fn cache_evict_to_cap(@inout entries: [CacheEntryStat], total: u64, cap: u64, now: u64) {
    if total <= cap {
        return
    }

    entries.sort_by(cache_entry_older)

    var left   = total
    var target = cap / 4 * 3
    for var i: usize = 0; i < entries.size() && left > target; ++i {
        var *e = &entries[i]
        if e->at != 0 && (e->at >= now || now - e->at < CACHE_RECENT_STORE_NS) {
            break // sorted: everything after it is as recent
        }

        if e->pinned {
            continue
        }

        if e->tree {
            LinkFS::remove_tree(e->path)
        } else {
            LinkFS::remove(e->path)
        }

        left -= e->bytes
    }
}

pub class ObjectCache {
    pub var on: bool = false
    /// <cache-dir>/kairo-cache-v<CACHE_SCHEMA>/<F>: the store for this F.
    pub var  dir:    string = ""
    pub var  f_hash: string = ""
    priv var _root:  string = "" ///< <cache-dir>/kairo-cache-v<CACHE_SCHEMA>: every F's store
    /// The run-wide part of every key: the clang diagnostic words (set by
    /// begin_run). The headers are per TU (tu_headers).
    pub var run_part: string = ""
    /// Objects hold token positions, as with debug info, coverage or a
    /// sanitizer whose checks report their place: so do the keys (HashSink's
    /// with_locs), and the cc1 words keep their paths. One TU's stream can
    /// ask for them on its own (CodegenJob::place_keyed)
    pub var with_locs: bool  = false
    pub var reused:    usize = 0
    pub var compiled:  usize = 0
    pub var stored:    usize = 0

    priv var _f_lines:   string   = ""    ///< F's parts, one per line, for the record
    priv var _diag_part: string   = ""    ///< clang -W words: what clang reports, not what it emits
    priv var _includes:  [string]         ///< -include files, hashed with the headers
    priv var _fmt:       u8       = 0     ///< 0 ELF, 1 Mach-O, 2 COFF
    priv var _bitcode:   bool     = false ///< the objects are bitcode (lto_bitcode)
    /// begin_run's view of the graph for tu_headers: every header file once
    /// (index = rank in path order) with its content hash (filled on first
    /// use), whether it is imported as C and whether clang counts it a
    /// system header in every set that lists it; header kfid -> index;
    /// Kairo module fid -> index into _edges, its import edge targets.
    priv var _hdr_path: [string]
    priv var _hdr_hash: [string]
    priv var _hdr_c:    [u8]
    priv var _hdr_sys:  [u8]
    priv var _hdr_time: [u8] ///< a __DATE__, __TIME__ or __TIMESTAMP__ expansion was spelled or sits in it
    priv var _hdr_of:   llvm::DenseMap<u64, u32>
    priv var _mod_of:   llvm::DenseMap<u64, u32>
    /// -g only: each header's place in the merged PCH's file order, and the
    /// hash of that order's every prefix (paths and contents).
    priv var _hdr_pos:    [u32]
    priv var _prefix:     [string]
    priv var _edges:      [[u32]]
    priv var _hdr_global: string   = "" ///< in every TU's headers: the merged-PCH verdict and -include files
    /// The store is the per-user default, shared by every checkout the user
    /// builds: a user header's key line holds its whole path (setup says why).
    priv var _paths: bool = false
    /// The form a path has in every key: what the object records
    pub var  paths: RecordedPaths
    priv var _sde:  bool          = false ///< -source-date-epoch fixes the time macros (it is in F)
    /// setup made the store: no TU has an object in it
    priv var _fresh: bool = false
    /// The TU tu_headers was last asked for reaches a header a time macro
    /// expanded in, and no -source-date-epoch fixes it: its object is
    /// neither fetched nor stored (CodegenJob::time_macro).
    pub var  tu_time:  bool   = false
    priv var _tu_part: string = "" ///< the "headers" (and "iface-walk") lines of the TU key() was last asked for
    /// The entries this run fetched or stored: gc's size bound never
    /// evicts one, so the generation in use survives a size sweep of a
    /// store parallel runs fill.
    priv var _used: llvm::StringSet<llvm::MallocAllocator>
    /// _used's and `stored`'s, while objects are stored side by side
    priv var _mu: kairo::std::Mutex

    fn ObjectCache(self) = default

    /// F for this backend and options, under `cache_dir`; false
    /// (nothing is cached) without a cache dir or a ready backend, for
    /// an object format other than ELF, Mach-O and COFF, or when the
    /// running compiler's content cannot be hashed (objcache_build_id).
    ///
    /// `default_store`: `cache_dir` is the per-user store, not one
    /// --cache-dir named. Every checkout the user builds shares it, and
    /// an object can hold a user header's path without -g (`__FILE__`,
    /// `assert` in an inline function), so each non-system header is keyed
    /// by its whole path there; a --cache-dir store keys it by file name
    /// and stays relocatable (Incremental.md#keys-in-the-object). System
    /// headers stay keyed by content in both.
    ///
    /// `user_lines`: any object can hold a token's line without -g, by a
    /// clang word of the user's (FlagTranslator::tu_words_hold_lines) or
    /// because nothing would say which one does
    pub fn setup(self,
                 be:              *ClangBackend?,
                 const cache_dir: string,
                 default_store:   bool,
                 user_lines:      bool) -> bool {
        self.on = false
        if cache_dir.is_empty() || be == &null || !be->ready() {
            return false
        }

        var build = objcache_build_id()
        if build.is_empty() {
            return false
        }

        self._paths    = default_store
        self.with_locs = user_lines
        var args = be->invocation_args()
        for *a in args {
            if a->starts_with("-debug-info-kind=") || *a == "-fcoverage-mapping" {
                self.with_locs = true
            }
        }

        // The record needs a section every link leaves out (record_text). A
        // wasm custom section is copied into the linked module, so a format
        // without such a section caches nothing.
        var norm = llvm::Triple::normalize(kairo::sref(be->triple()))
        var tt   = llvm::Triple(llvm::Twine(norm))
        if tt.isOSBinFormatMachO() {
            self._fmt = 1
        } else if tt.isOSBinFormatCOFF() {
            self._fmt = 2
        } else if !tt.isOSBinFormatELF() {
            return false
        }

        self._bitcode = lto_bitcode(be->invocation())
        self._f_lines = self._fingerprint(be, &args, build)
        self.f_hash   = ObjectCache::hash(self._f_lines)
        self._root    = cache_dir.copy() + "/" + cache_dir_name()
        self.dir      = self._root.copy() + "/" + self.f_hash
        var objects = self.dir.copy() + "/objects"
        self._fresh = !LinkFS::is_dir(objects)
        if !LinkFS::make_dirs(objects) {
            return false
        }

        self.on = true
        return true
    }

    /// xxh3-128 of `s`, 32 hex digits.
    pub static fn hash(const s: string) -> string {
        return objcache_hash128(kairo::sref(s))
    }

    /// what the run's TUs share: the header files of the graph (by
    /// content, not yet hashed), the import edges that say which a TU
    /// can reach, and the clang words that decide what clang reports.
    ///
    /// ### Parameters
    /// - `mods`: every Kairo TU of the graph.
    /// - `edges`: parallel: each one's import edge targets (Kairo modules
    ///   and the header files of its ffi closures alike,
    ///   TranslationUnit::import_edges).
    ///
    /// Every TU compiles against the whole graph's headers (one
    /// merged PCH), but its key holds only the headers its stream can
    /// reach (tu_headers): a header kcc's graph adds, or one only an
    /// unrelated module imports, is no input of this TU's C++.
    /// By content and spelling, never by mtime: a copied checkout
    /// hashes the same, a touched header does not invalidate.
    pub fn begin_run(self,
                     sets:              [const unsafe *HeaderSet;],
                     merged_ok:         bool,
                     const merged_time: [string],
                     mods:              [const u32;],
                     edges:             [const [u32];]) {
        // Each header file once, by path, in path order: an index must not
        // follow which set or which graph listed a file first (tu_headers
        // sorts its lines on its own, path order is no key's).
        var paths: [string]
        var kfids: [u32]
        var sys:   [u8]
        var seen            = llvm::StringMap<u32>()
        for var hs: unsafe *HeaderSet in sets {
            for var i: usize = 0; i < hs->files.size(); ++i {
                if hs->files[i].kfid == 0 {
                    continue
                }

                paths.push(hs->files[i].path.copy())
                kfids.push(hs->files[i].kfid)
                sys.push(
                    if (hs->files[i].is_system) => (1 as u8) else => 0 as u8,
                )
            }
        }

        // Where the parses expanded a time macro (HeaderSet::time_files,
        // CodegenPCH::time_files), by the same FileEntry names as `files`.
        var timed = llvm::StringSet<llvm::MallocAllocator>()
        for var hs: unsafe *HeaderSet in sets {
            for *p in hs->time_files {
                timed.insert(kairo::sref(*p))
            }
        }

        for const *p in merged_time {
            timed.insert(kairo::sref(*p))
        }

        var ix: [usize]
        for var i: usize = 0; i < paths.size(); ++i {
            ix.push(i)
        }

        var *pp = &paths
        ix.sort_by(
            fn (a: *const usize, b: *const usize) |pp| -> Ordering = (*pp)[*a] <=> (*pp)[*b],
        )

        for var r: usize = 0; r < ix.size(); ++r {
            var p      = paths[ix[r]].copy()
            var at     = seen.find(kairo::sref(p))
            var h: u32 = 0
            if at == seen.end() {
                h = (self._hdr_path.size() as u32)
                seen.try_emplace(kairo::sref(p), h)
                self._hdr_time.push(
                    if (timed.contains(kairo::sref(p))) => (1 as u8) else => 0 as u8,
                )

                self._hdr_path.push(p)
                self._hdr_hash.push("")
                self._hdr_c.push(0 as u8)
                self._hdr_sys.push(sys[ix[r]])
            } else {
                h = at->second
                if sys[ix[r]] == (0 as u8) {
                    self._hdr_sys[h as usize] = (0 as u8)
                }
            }

            self._hdr_of.try_emplace(kfids[ix[r]] as u64, h)
        }

        // A direct import written `ffi "c"` is wrapped in extern "C": the
        // header's line says so (its root file is the closure's first).
        for var hs: unsafe *HeaderSet in sets {
            for var i: usize = 0; i < hs->headers.size() && i < hs->c_linkage.size(); ++i {
                if hs->c_linkage[i] == (0 as u8) {
                    continue
                }

                var unsafe *ks = hs->closure_kfids(
                    HeaderSetCache::resolve_spelling(hs, hs->headers[i].copy()),
                )

                if ks->size() == 0 {
                    continue
                }

                var it = self._hdr_of.find((*ks)[0] as u64)
                if it != self._hdr_of.end() {
                    self._hdr_c[it->second as usize] = (1 as u8)
                }
            }
        }

        // -g: the merged PCH's file order, each file once, as clang meets
        // it (the sets in the order the PCH takes them, each set's files
        // in first-touch order), and the running hash of its prefixes
        // (tu_headers says why).
        if self.with_locs {
            var placed: [u8]
            placed.resize(self._hdr_path.size(), 0 as u8)
            self._hdr_pos.resize(self._hdr_path.size(), u32::MAX)
            var run = ""
            for var hs: unsafe *HeaderSet in sets {
                for var i: usize = 0; i < hs->files.size(); ++i {
                    var it = self._hdr_of.find(hs->files[i].kfid as u64)
                    if it == self._hdr_of.end() {
                        continue
                    }

                    var h = (it->second as usize)
                    // System headers only (tu_headers says why).
                    if !hs->files[i].is_system {
                        continue
                    }

                    if placed[h] != (0 as u8) {
                        continue
                    }

                    placed[h]        = (1 as u8)
                    self._hdr_pos[h] = (self._prefix.size() as u32)
                    run = ObjectCache::hash(
                        run + "\n" + self.paths.of(self._hdr_path[h]) + " " + self._content_of(
                            h,
                        ),
                    )

                    self._prefix.push(run.copy())
                }
            }
        }

        for var i: usize = 0; i < mods.size(); ++i {
            self._mod_of.try_emplace(mods[i] as u64, (i as u32))
        }

        self._edges.clear()
        for const *row in edges {
            var r: [u32]
            for const *t in *row {
                r.push(*t)
            }

            self._edges.push(r)
        }

        var g = f"merged {merged_ok}\n"
        // An -include file is lexed by the TU's own preprocessor, whose
        // expansions the TU's compile reports itself (KairoInject::saw_time).
        for *p in self._includes {
            g += "include " + (if (self.with_locs
                                   || self._paths
                                   || self.paths.maps()) => (self.paths.of(*p))
                               else => LinkFS::filename(*p)) + " " + objcache_file_hash(
                kairo::sref(*p),
            ) + "\n"
        }

        self._hdr_global = g.copy()
        self.run_part    = "diag " + ObjectCache::hash(self._diag_part) + "\n"
    }

    /// the hash of the headers TU `fid`'s key holds: every header
    /// file reachable from a module its stream draws on.
    ///
    /// ### Parameters
    /// - `files`: the files its stream's anchored tokens came from
    ///   (HashSink::files).
    ///
    /// The modules are the TU and every module a token came from
    /// (an imported signature, an inline body, a witness row of
    /// a module the TU does not import); from each, its imports,
    /// transitively, and the header files of every ffi closure on
    /// the way, plus any header a token came from directly. That is
    /// everything the stream can name a header declaration through.
    /// Each line: the file's name (its whole path under -g, where
    /// debug info records it), its content hash, and `c` when it is
    /// imported as C; the lines are hashed sorted, so without -g the key
    /// does not depend on where any include root sits. A header no such
    /// module reaches is not in the key even though the merged PCH holds
    /// it (Compiler/Spec/Incremental.md, deviation 3).
    pub fn tu_headers(self, fid: u32, const files: [u32]) -> string {
        var hmark: [u8]
        hmark.resize(self._hdr_path.size(), 0 as u8)
        var mmark: [u8]
        mmark.resize(self._edges.size(), 0 as u8)
        var work: [usize]
        var start         = files.copy()
        start.push(fid)
        for var f: u32 in start {
            var mi = self._mod_of.find(f as u64)
            if mi != self._mod_of.end() {
                if mmark[mi->second as usize] == (0 as u8) {
                    mmark[mi->second as usize] = (1 as u8)
                    work.push(mi->second as usize)
                }

                continue
            }

            var hi = self._hdr_of.find(f as u64)
            if hi != self._hdr_of.end() {
                hmark[hi->second as usize] = (1 as u8)
            }
        }

        while !work.is_empty() {
            var m = work.remove(work.size() - 1)
            for t in self._edges[m] {
                var mi = self._mod_of.find(t as u64)
                if mi != self._mod_of.end() {
                    if mmark[mi->second as usize] == (0 as u8) {
                        mmark[mi->second as usize] = (1 as u8)
                        work.push(mi->second as usize)
                    }

                    continue
                }

                var hi = self._hdr_of.find(t as u64)
                if hi != self._hdr_of.end() {
                    hmark[hi->second as usize] = (1 as u8)
                }
            }
        }

        var lines: [string]
        var last:  u32      = u32::MAX
        var time            = false
        for var i: usize = 0; i < hmark.size(); ++i {
            if hmark[i] == (0 as u8) {
                continue
            }

            // With a map, whether it covers a header decides what `__FILE__`
            // in it expands to, so the mapped path is in the key
            var whole = self.with_locs
                || self.paths.maps()
                || (self._paths && self._hdr_sys[i] == (0 as u8))
            var name = if (whole) => (self.paths.of(self._hdr_path[i]))
                       else => LinkFS::filename(self._hdr_path[i])
            var line = name + " " + self._content_of(i)
            if self._hdr_time[i] != (0 as u8) {
                time = true
            }

            // A system header declares its own C linkage, so the extern "C"
            // an `ffi "c"` import wraps it in changes nothing it emits; only
            // a user header's line says how it was imported.
            if self._hdr_c[i] != (0 as u8) && self._hdr_sys[i] == (0 as u8) {
                line += " c"
            }

            lines.push(line)
            if self.with_locs && i < self._hdr_pos.size() && self._hdr_pos[i] != u32::MAX {
                if last == u32::MAX || self._hdr_pos[i] > last {
                    last = self._hdr_pos[i]
                }
            }
        }

        // hashed in line order, not _hdr_path's: path order moves with where
        // each include root sits (the compiler's own headers against the
        // project's), so a moved tree would miss every key without -g
        lines.sort()
        var h = self._hdr_global.copy()
        for *l in lines {
            h += *l
            h += "\n"
        }

        // -g: debug info names the FIRST declaration of a header entity
        // the object uses, and with every set in one PCH that can be in a
        // file this TU does not reach: C library headers repeat typedefs
        // behind guards (glibc's ssize_t in <stdio.h>, <unistd.h> and
        // <sys/types.h>), so whichever another module's import put first
        // declares it. Such a file is met before the last one this TU
        // reaches (the entity is declared there too), so every system file
        // up to it, in the PCH's order, with its content, is in the key; the
        // ones after it cannot declare first what this TU uses. Project and
        // LLVM headers (not system) define each entity once, behind one
        // guard, so their order does not move a declaration (Incremental.md,
        // deviation 3). Without -g a declaration's place never reaches the
        // object.
        if last != u32::MAX {
            h += "prefix " + self._prefix[last as usize] + "\n"
        }

        // a reachable header expanded __DATE__/__TIME__/__TIMESTAMP__ in
        // this run's parses: unless -source-date-epoch fixes them, the
        // object holds when it was built, and no key can say when, so the
        // driver neither fetches nor stores it (a key with the time in it
        // would fill the store with entries no build reads)
        self.tu_time = time && !self._sde
        return ObjectCache::hash(h)
    }

    /// The content hash of header `i`, computed once.
    priv fn _content_of(self, i: usize) -> string {
        if self._hdr_hash[i].is_empty() {
            self._hdr_hash[i] = objcache_file_hash(
                kairo::sref(self._hdr_path[i]),
            )
        }

        return self._hdr_hash[i].copy()
    }

    /// -source-date-epoch fixes what __DATE__, __TIME__ and __TIMESTAMP__
    /// expand to (it is in F), so an object holding them is a key's.
    pub fn dates_fixed(self) -> bool {
        return self._sde
    }

    /// O(m) for a TU whose stream hashed to `stream` and whose reachable
    /// headers to `headers` (tu_headers); `iface` is whether it compiles
    /// under an interface PCH (what clang loads differs), and `writer`
    /// the module and the recorded path of the PCH's first TU, which writes the stream helpers
    /// every TU of the PCH shares: anchored at that TU's file, they put its
    /// name in a -g object's debug info, so with -g it is in the key (and
    /// ignored without: nothing else of the writer reaches an object).
    ///
    /// `walk`, when not empty, names what the Sema agreement walk of that
    /// PCH covers in the files that are no TU of it whose findings this TU
    /// carries (FrontendAction's walk_carrier): each file and the TUs whose
    /// streams reach it, so an object of a build where other TUs reach them
    /// is another key's. The TUs are named by module, not by content: an
    /// edit to another TU that changes what the walk finds in such a file
    /// leaves this key as it is (fetch then serves the finding-bearing
    /// entry first).
    ///
    /// `line`, when not empty, says which object of a `@set_file_target`
    /// file this is (its level, its role, and for the line object its
    /// companions' keys, since what they define decides what it defines):
    /// one stream compiles to several objects there.
    ///
    /// Remembers `headers`, `walk` and `line` for the record and fetch of
    /// the same TU, which the driver asks for next.
    pub fn key(self,
               const stream:  string,
               iface:         bool,
               const headers: string,
               const writer:  string,
               const walk:    string,
               const line:    string = "") -> string {
        self._tu_part = "headers " + headers + "\n"
        if !walk.is_empty() {
            self._tu_part += "iface-walk " + walk + "\n"
        }

        if !line.is_empty() {
            self._tu_part += "level " + ObjectCache::clean(line) + "\n"
        }

        var w = if (iface && self.with_locs) => ("iface-writer " + writer + "\n") else => ""
        return ObjectCache::hash(
            f"F {self.f_hash}\nstream {stream}\n{self._tu_part}{self.run_part}iface {iface}\n{w}emit obj\n",
        )
    }

    /// The record `key`'s object carries (Compiler/Spec/Incremental.md#keys-in-the-object).
    /// The ABI number comes right after the schema: kld reads it there, and
    /// takes a record without one for an object older than the number.
    pub fn record(self,
                  const key:      string,
                  const modname:  string,
                  const src_hash: string,
                  const stream:   string) -> string {
        var r = cache_record_magic() + "\n"
        r += f"schema {CACHE_SCHEMA}\n"
        r += cache_record_abi_key() + f"{KAIRO_ABI_NUMBER}\n"
        r += "F " + self.f_hash + "\n"
        r += "O " + key + "\n"
        r += "module " + modname + "\n"
        r += "src " + src_hash + "\n"
        r += "stream " + stream + "\n"
        r += self._tu_part
        r += self.run_part
        r += self._f_lines
        r += "end\n"
        return r
    }

    /// the record as CodegenBackend::set_record takes it. For a native
    /// object, one top-level `asm(...)` string for the TU's stream: a
    /// section of its own, kept out of every link by its flags, then
    /// back to .text. For a bitcode object, the record itself: in the
    /// stream it would be module asm, which the module's hash covers, so
    /// the backend adds it to the finished object
    /// (objcache_record_block).
    ///
    /// Either way an object cut short by a crash has no complete record
    /// to match: the section is written by clang with the object, the
    /// block only into a whole object, which then replaces clang's in one
    /// rename. The record holds only [A-Za-z0-9 ._:/+=,()-] (_clean), so
    /// it needs no quoting beyond the C++ literal's own.
    pub fn record_text(self, const record: string) -> string {
        if self._bitcode {
            return record.copy()
        }

        var open = ""
        if self._fmt == (1 as u8) {
            // ld64.lld drops a debug section only in __DWARF: in any other
            // segment it is linked into the program.
            open = ".section __DWARF,__cache,regular,debug"
        } else if self._fmt == (2 as u8) {
            open = ".section .kcache,\x22dn\x22"
        } else {
            open = ".pushsection .kairo.cache,\x22e\x22,%progbits"
        }

        var close        = if (self._fmt == (0 as u8)) => (".popsection") else => ".text"
        var body         = ""
        var start: usize = 0
        for var i: usize = 0; i <= record.size(); ++i {
            if i < record.size() && record.data()[i] != ('\n' as u8) {
                continue
            }

            if i > start {
                body += ".ascii \x22" + record[start..i].copy() + "\\n\x22\n"
            }

            start = i + 1
        }

        // As a C++ string literal: the asm text's quotes and newlines escaped.
        var text = open + "\n" + body + close + "\n"
        return "\x22" + c_escape(text, CEscapeStyle::Readable) + "\x22"
    }

    /// Whether a TU most likely compiles, asked before its key is known, of
    /// the object an earlier run left at `kept` and the hash of its source.
    /// With no such object only a store with nothing in it says so. A wrong
    /// yes costs a processor work nobody reads, a wrong no only time
    pub fn likely_compiles(self, const kept: string, const src: string) -> bool {
        var have = ObjectCache::_record_of(kept)
        if have.is_empty() {
            return self._fresh
        }

        return !(f"\nF {self.f_hash}\n" in have && f"\nsrc {src}\n" in have)
    }

    /// makes `out` hold `key`'s object: true when it already does
    /// (its own record says so) or when the store has one, copied in.
    /// False is a miss: compile it.
    ///
    /// ### Parameters
    /// - `kept`: where `out` will be moved, "" when it is written in
    ///   place. The object an earlier run left there is linked to `out`
    ///   first, so one that already holds `key` is not copied.
    /// - `why`: on a miss of an `out` that holds an older record,
    ///   the record lines that differ, for -v.
    /// - `found`: the Sema agreement findings stored with the object
    ///   (store), "" for an object that has none.
    pub fn fetch(self,
                 const key:    string,
                 const out:    string,
                 const kept:   string,
                 @inout why:   string,
                 @inout found: string) -> bool {
        found = ""
        if !self.on {
            return false
        }

        // The store decides, never `out` alone: `out` carries the record of
        // every object compiled with the cache on, stored or not, and one
        // clang reported on is never stored (its diagnostics are not in
        // the record), so trusting `out` would drop them on the next run.
        // `out` matching too only saves the copy.
        var served = false
        var borrowed = !kept.is_empty()
            && llvm::sys::fs::create_hard_link(
                llvm::Twine(kairo::sref(kept)),
                llvm::Twine(kairo::sref(out)),
            ).value() == 0
        finally {
            // the compile writes a file of its own, never the kept one's bytes
            if borrowed && !served {
                LinkFS::remove(out)
            }
        }

        var have  = ObjectCache::_record_of(out)
        var entry = self._entry(key)
        var obj   = ""
        var hit   = false
        // An object with findings is another entry, served only with its
        // findings whole: without them it would pass for one the walk had
        // nothing to say about. Looked for first: a finding in a body the
        // interface PCH holds is found by the build that walks the PCH, so
        // one key can have been stored both ways, and the entry that says
        // more is the one to serve.
        var beside = self._entry_found(key)
        if ObjectCache::_entry_holds(beside, key, &obj) {
            var text = ""
            if LinkFS::read(self._found_path(key), &text) && agree_text_whole(text, key) {
                entry = beside.copy()
                found = text.copy()
                hit   = true
                self._used.insert(kairo::sref(self._found_path(key)))
                touch_now(self._found_path(key))
            }
        }

        if !hit {
            hit = ObjectCache::_entry_holds(entry, key, &obj)
        }

        if !hit {
            if ObjectCache::_record_key(have) == key {
                why = " nothing, but the build that compiled it did not store it (its -v log says why)"
            } else if !have.is_empty() {
                why = self._diff(have)
            }

            return false
        }

        // used now: gc ages an entry from its last use, not its store
        touch_now(entry)
        if ObjectCache::_record_key(have) == key || publish_bytes(out, obj) {
            self._used.insert(kairo::sref(entry))
            served = true
            return true
        }

        if !have.is_empty() {
            why = self._diff(have)
        }

        return false
    }

    /// stores `out` (just compiled under `key`, with nothing
    /// said by clang) as the store's entry for `key`; true when
    /// stored. Only an object whose own record names `key` is
    /// stored, so a compile that wrote something else can never be
    /// served. Any thread, each with a key of its own.
    ///
    /// ### Parameters
    /// - `found`: the Sema agreement findings of that compile as text
    ///   (agree_encode), "" when it has none. They cannot be in
    ///   the object's record, which is made before clang's Sema
    ///   runs, so they are a file beside the object, and the object
    ///   is filed under a name fetch serves only together with them.
    pub fn store(self, const key: string, const out: string, const found: string) -> bool {
        if !self.on {
            return false
        }

        var obj = ""
        if !LinkFS::read(out, &obj)
            || ObjectCache::_record_key(ObjectCache::_record_in(obj)) != key {
            return false
        }

        var entry = self._entry(key)
        if !found.is_empty() {
            // The findings first: an object without them is never served.
            // Written again over an entry that is there: they place the
            // findings in this run's bytes of the files they name.
            if !publish_bytes(self._found_path(key), found) {
                return false
            }

            self._note_used(self._found_path(key))
            entry = self._entry_found(key)
        }

        // Content addressed: a whole entry whose record names this key is
        // these bytes already. One that is not (cut short, edited, foreign)
        // is replaced, or it would be a miss on every run.
        var old = ""
        if ObjectCache::_entry_holds(entry, key, &old) {
            self._note_used(entry)
            touch_now(entry)
            return true
        }

        if !publish_bytes(
            entry,
            obj.copy() + objcache_entry_trailer(kairo::sref(obj)),
        ) {
            return false
        }

        self._note_used(entry, true)
        return true
    }

    priv fn _note_used(self, const entry: string, stored: bool = false) {
        var lock = kairo::std::LockGuard(self._mu)
        self._used.insert(kairo::sref(entry))
        self.stored += if (stored) => (1 as usize) else => 0
    }

    /// removes what no run has used or stored for 30 days, and
    /// private copies a crashed store left (a day old); then, while
    /// the entries left hold more than CACHE_OBJECTS_MAX_BYTES, the
    /// least recently used ones this run did not use, down to three
    /// quarters of it (without the cap, every build of a changed tree
    /// stores a full new generation, so the cache grows with each
    /// rebuild). Run once per run that stored, which a fully reused
    /// run never is. Over every F's objects in the store, not only
    /// this run's: an F no compiler computes any more (an older
    /// compiler's, another option set's) is never swept by a run of
    /// its own.
    ///
    /// An entry's mtime is its last use: store writes it and fetch
    /// refreshes it on every hit (touch_now). Removing one cannot
    /// break a parallel build that shares the store: fetch reads an
    /// entry whole, and a read that finds it gone is a miss. An entry
    /// this run fetched or stored is kept (_used), and so is one used
    /// in the last CACHE_RECENT_STORE_NS, a parallel run's
    /// generation.
    pub fn gc(self) {
        if !self.on || self.stored == 0 {
            return
        }

        var now                     = now_ns()
        var kept:  [CacheEntryStat]
        var total: u64              = 0
        for *f in LinkFS::list_dir(self._root) {
            var objs = self._root.copy() + "/" + *f + "/objects"
            if !LinkFS::is_dir(objs) {
                continue // the incremental records' `mod`
            }

            for *name in LinkFS::list_dir(objs) {
                var p       = objs.copy() + "/" + *name
                var partial = is_leftover_temp(*name)
                var last    = LinkFS::mtime(p)
                var limit = if (partial) => (CACHE_PARTIAL_MAX_AGE_NS)
                            else => CACHE_ENTRY_MAX_AGE_NS
                if last != 0 && now > last && now - last > limit {
                    LinkFS::remove(p)
                    continue
                }

                if !partial {
                    var bytes = LinkFS::size(p)
                    var used  = self._used.contains(kairo::sref(p))
                    kept.push(
                        CacheEntryStat { path: p.copy(), at: last, bytes: bytes, pinned: used },
                    )

                    total += bytes
                }
            }
        }

        cache_evict_to_cap(&kept, total, CACHE_OBJECTS_MAX_BYTES, now)
    }

    priv fn _entry(self, const key: string) -> string {
        return self.dir.copy() + "/objects/" + key + ".o"
    }

    /// The entry of an object stored with Sema agreement findings, and the
    /// findings' file.
    priv fn _entry_found(self, const key: string) -> string {
        return self.dir.copy() + "/objects/" + key + ".f.o"
    }

    priv fn _found_path(self, const key: string) -> string {
        return self.dir.copy() + "/objects/" + key + ".agree"
    }

    /// The record section of `path`, "" when there is none or it is not
    /// ours.
    priv static fn _record_of(const path: string) -> string {
        if !LinkFS::is_file(path) {
            return ""
        }

        return ObjectCache::_ours(objcache_record(kairo::sref(path)))
    }

    /// The record section of the object `bytes`, as _record_of.
    priv static fn _record_in(const bytes: string) -> string {
        return ObjectCache::_ours(objcache_record_bytes(kairo::sref(bytes)))
    }

    priv static fn _ours(const r: string) -> string {
        if !r.starts_with(cache_record_magic() + "\n") {
            return ""
        }

        return r.copy()
    }

    /// The store entry `path` is whole (objcache_entry_object) and its
    /// object was built under `key`; the object in `obj`.
    priv static fn _entry_holds(const path: string, const key: string, @inout obj: string) -> bool {
        return LinkFS::is_file(path)
            && objcache_entry_object(kairo::sref(path), &obj)
            && ObjectCache::_record_key(ObjectCache::_record_in(obj)) == key
    }

    /// The O line of a record of this schema that ends whole; "" otherwise.
    priv static fn _record_key(const r: string) -> string {
        if r.is_empty() || !r.ends_with("end\n") {
            return ""
        }

        if find(r, f"\nschema {CACHE_SCHEMA}\n", 0) == usize::MAX {
            return ""
        }

        var at = find(r, "\nO ", 0)
        if at == usize::MAX {
            return ""
        }

        var start = at + 3
        var stop  = start
        while stop < r.size() && r.data()[stop] != ('\n' as u8) {
            stop += 1
        }

        return r[start..stop].copy()
    }

    /// The lines of `have` that a record built now would not hold: the
    /// parts that changed (stream, headers, an F part), for -v.
    priv fn _diff(self, const have: string) -> string {
        var out          = ""
        var start: usize = 0
        for var i: usize = 0; i <= have.size(); ++i {
            if i < have.size() && have.data()[i] != ('\n' as u8) {
                continue
            }

            var line = have[start..i].copy()
            start = i + 1
            var sp = find(line, " ", 0)
            if sp == usize::MAX {
                continue
            }

            if line.starts_with("headers ") || line.starts_with("iface-walk ") {
                if find(self._tu_part, line.copy() + "\n", 0) == usize::MAX {
                    out += " " + line[0..sp].copy()
                }
            } else if line.starts_with("diag ") {
                if find(self.run_part, line.copy() + "\n", 0) == usize::MAX {
                    out += " " + line[0..sp].copy()
                }
            } else if line.starts_with(fingerprint_prefix()) {
                if find(self._f_lines, line.copy() + "\n", 0) == usize::MAX {
                    out += " " + line[0..sp].copy()
                }
            }
        }

        if find(self._tu_part, "iface-walk ", 0) != usize::MAX
            && find(have, "\niface-walk ", 0) == usize::MAX {
            out += " iface-walk"
        }

        if out.is_empty() {
            out = " stream"
        }

        return out
    }

    /// F's parts, one per line.
    ///
    /// The version counts by its core, MAJOR.MINOR.PATCH, and the
    /// compiler by its build id (objcache_build_id), every build: the
    /// store is per user and outlives the compiler that filled it, and
    /// two compilers of one core (two development builds, a rebuilt
    /// release) can emit different objects for one stream, so a new
    /// compiler must never read an old one's objects.
    ///
    ///          The cc1 words go in whole but for the diagnostic ones (-W:
    ///          they change what clang reports, which keys separately as
    ///          run_part's diag, not what it emits), and, without debug
    ///          info, the ones that only name a path: include roots, the
    ///          resource dir, the sysroot and the compilation dir reach an
    ///          object only through the headers they find (hashed by
    ///          content) or through debug info. With -g they stay, since the
    ///          object records them.
    priv fn _fingerprint(self, be: *ClangBackend, args: *[string], const build: string) -> string {
        // KAIRO_TEST_VERSION stands in for the version in the tests, which
        // have only development builds to run
        var ver = LinkFS::env(EnvNames::kairo_test_version())
        if ver.is_empty() {
            ver = kairo_version()
        }

        var core = ObjectCache::_version_core(ver)
        var out  = fingerprint_schema_key() + f" {CACHE_SCHEMA}\n"
        out += fingerprint_version_key() + " " + core + "\n"
        out += "f.build " + build + "\n"

        out += "f.clang " + ObjectCache::_clean(objcache_clang_version()) + "\n"
        out += "f.triple " + ObjectCache::_clean(be->triple()) + "\n"

        var opts               = ""
        var dirs:     [string] // with debug info, each word that names a folder, then the folder
        var skip_next          = false
        var n                  = args->size()
        for var i: usize = 0; i < n; ++i {
            var a = (*args)[i].copy()
            if skip_next {
                skip_next = false
                continue
            }

            if a == "-include" && i + 1 < n {
                self._includes.push((*args)[i + 1].copy())
                skip_next = true
                continue
            }

            if a.starts_with("-W") {
                self._diag_part += a + "\n"
                continue
            }

            if a == "-source-date-epoch" {
                self._sde = true
            }

            // A map reaches the object only through the paths it changes, and
            // each of those is in the key as mapped
            if self.paths.take(a) {
                continue
            }

            // A word naming an input file (a pass plugin, an ignorelist, a
            // profile) by the file's content, never its path: a plugin
            // rebuilt in place is another F, a copy at another path the same.
            var cut = ObjectCache::_input_file_joined(a)
            if cut > 0 {
                opts += a[0..cut].copy() + ObjectCache::_input_file(
                    a[cut..].copy(),
                ) + "\n"
                continue
            }

            if i + 1 < n && ObjectCache::_input_file_word(a) {
                opts += a + "\n" + ObjectCache::_input_file((*args)[i + 1]) + "\n"
                skip_next = true
                continue
            }

            // The header search roots, with or without -g: what they find is
            // in each TU's headers by content (and, with -g, by the path the
            // debug info records), so a root that finds nothing a TU reaches
            // (kfmt's own -I) does not split the store from kairo's.
            if ObjectCache::_search_root_word(a) {
                skip_next = true
                continue
            }

            if ObjectCache::_search_root_joined(a) {
                continue
            }

            if ObjectCache::_location_word(a) {
                skip_next = true
                if self.with_locs && i + 1 < n {
                    dirs.push(a)
                    dirs.push((*args)[i + 1].copy())
                }

                continue
            }

            if a.starts_with("-fdebug-compilation-dir=")
                || a.starts_with("-fcoverage-compilation-dir=") {
                if self.with_locs {
                    var at = find(a, "=", 0) + 1
                    dirs.push(a[0..at].copy())
                    dirs.push(a[at..].copy())
                }

                continue
            }

            opts += a + "\n"
        }

        // Last: a map can follow the word it applies to
        for var i: usize = 0; i + 1 < dirs.size(); i += 2 {
            opts += dirs[i]
            opts += "\n" + self.paths.of(dirs[i + 1]) + "\n"
        }

        out += "f.options " + ObjectCache::hash(opts) + "\n"
        return out
    }

    /// The cc1 words of ClangBackend::invocation_args() that name a header
    /// search root and take the next word as theirs. Must list every such
    /// word FlagTranslator and ClangBackend spell: one missing here keys the
    /// store on the root's path, so two tools with different roots stop
    /// sharing it.
    priv static fn _search_root_word(const a: string) -> bool {
        return a == "-I" || a == "-iquote" || a == "-isystem" || a == "-idirafter"
    }

    /// The same roots spelled as one word (`-I<dir>`).
    priv static fn _search_root_joined(const a: string) -> bool {
        return a.starts_with("-I")
            || a.starts_with("-isystem")
            || a.starts_with("-iquote")
            || a.starts_with("-idirafter")
    }

    /// The cc1 words, with the next word as theirs, that name only a path
    /// the object never records without debug info. Must list every such
    /// word FlagTranslator and ClangBackend spell, as _search_root_word.
    priv static fn _location_word(const a: string) -> bool {
        return a == "-resource-dir"
            || a == "-isysroot"
            || a == "-internal-isystem"
            || a == "-internal-externc-isystem"
            || a == "-main-file-name"
    }

    /// The length of the flag part of a cc1 word `<flag>=<file>` that names
    /// a file every compile reads, 0 for any other word. Must list every
    /// such word FlagTranslator and ClangBackend spell (-fpass-plugin=); the
    /// rest are clang's, which reach cc1 through what the driver derives.
    priv static fn _input_file_joined(const a: string) -> usize {
        var flags: [string] = [
            "-fpass-plugin=",
            "-fsanitize-ignorelist=",
            "-fsanitize-system-ignorelist=",
            "-fsanitize-coverage-allowlist=",
            "-fsanitize-coverage-ignorelist=",
            "-fprofile-sample-use=",
            "-fprofile-instrument-use-path=",
            "-fprofile-remapping-file=",
            "-fprofile-list=",
            "-fmemory-profile-use=",
            "-fxray-always-instrument=",
            "-fxray-never-instrument=",
            "-fxray-attr-list=",
            "-fthinlto-index=",
        ]

        for const *f in flags {
            if a.starts_with(*f) && a.size() > f->size() {
                return f->size()
            }
        }

        return 0
    }

    /// The cc1 words that name such a file in the next word.
    priv static fn _input_file_word(const a: string) -> bool {
        return a == "-load"
            || a == "-mlink-bitcode-file"
            || a == "-mlink-builtin-bitcode"
            || a == "-ivfsoverlay"
    }

    /// An input file's part of F: its content hash; its path when it
    /// cannot be read (the compile then fails on it, and nothing is stored).
    priv static fn _input_file(const path: string) -> string {
        var h = objcache_file_hash(kairo::sref(path))
        if h.is_empty() {
            return "unreadable " + path
        }

        return "file " + h
    }

    /// `0.2.0` of `kairo-0.2.0+dev.20261108`: the first MAJOR.MINOR.PATCH
    /// run of digits and dots; "" when there is none.
    priv static fn _version_core(const v: string) -> string {
        var n = v.size()
        for var i: usize = 0; i < n; ++i {
            if v.data()[i] < ('0' as u8) || v.data()[i] > ('9' as u8) {
                continue
            }

            if i > 0 && v.data()[i - 1] >= ('0' as u8) && v.data()[i - 1] <= ('9' as u8) {
                continue
            }

            var j    = i
            var dots = 0
            while j < n
                && (v.data()[j] >= ('0' as u8) && v.data()[j] <= ('9' as u8)
                    || v.data()[j] == ('.' as u8)) {
                if v.data()[j] == ('.' as u8) {
                    dots += 1
                }

                j += 1
            }

            if dots == 2 && v.data()[j - 1] != ('.' as u8) {
                return v[i..j].copy()
            }

            i = j
        }

        return ""
    }

    /// `s` with every byte outside [A-Za-z0-9 ._:/+=,()-] as `_`: what a
    /// record line may hold (record_text writes it into an .ascii string).
    priv static fn _clean(const s: string) -> string {
        var out = ""
        for var i: usize = 0; i < s.size(); ++i {
            var c = s.data()[i]
            var ok = c >= ('a' as u8) && c <= ('z' as u8)
                || c >= ('A' as u8) && c <= ('Z' as u8)
                || c >= ('0' as u8) && c <= ('9' as u8)
                || c == (' ' as u8)
                || c == ('.' as u8)
                || c == ('_' as u8)
                || c == (':' as u8)
                || c == ('/' as u8)
                || c == ('+' as u8)
                || c == ('=' as u8)
                || c == (',' as u8)
                || c == ('(' as u8)
                || c == (')' as u8)
                || c == ('-' as u8)
            if ok {
                out += s[i..i + 1].copy()
            } else {
                out += "_"
            }
        }

        return out
    }

    /// A module path for the record: its own characters cleaned the same way.
    pub static fn clean(const s: string) -> string {
        return ObjectCache::_clean(s)
    }
}
