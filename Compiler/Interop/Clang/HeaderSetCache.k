/// --- The Kairo Project --------------- Interop/Clang/HeaderSetCache.k --- ///
///
///   HeaderSetCache: maps a header-set key to its HeaderSet, one per build.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/STLExtras.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import Diagnostic::Engine::DiagEngine
import Interop::Clang::ClangBackend::{
    ClangBackend,
    ClangBackendConfig,
}
import Interop::Clang::CodegenPCH::CodegenPCH
import Interop::Clang::HeaderSet::{
    CODEGEN_PCH_GROUP,
    HEADER_BUILD_GROUP,
    HeaderSet,
}
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Native::TimeReport::{
    KTimeRecord,
    TimeReport,
}
import Support::Ascii::copy_strings
import Support::FileIO::VirtualFileManager::VirtualFileManager
import Support::NullAddr::is_null_addr
import Threading::ThreadPool::ThreadPool
import std::io

/// The most unions one start_shared parses: the first, and one more each
/// time a failed one blames some of its lists and not all of them.
const UNION_ROUNDS: usize = 4

/// key -> HeaderSet, one per build. Owned by CompilerInstance.
pub class HeaderSetCache {
    /// canonical key -> set. StringMap: probed with the key's own bytes.
    /// Minted from the parallel wave, so neither map nor `id` order is
    /// stable; all() sorts by key on the way out.
    priv var _sets: llvm::StringMap<unsafe *HeaderSet>
    /// ordered set ids and level words -> phase B's merged PCH of them
    /// (codegen_pch).
    priv var _codegen: llvm::StringMap<*CodegenPCH>
    priv var _mu:      kairo::std::Mutex
    priv var _be:      *ClangBackend
    priv var _pool:    *ThreadPool
    /// One clang parse for the build's header lists, not one per list.
    /// request() only records a list (a view); start_shared() parses their
    /// union. -fno-shared-header-set keeps one parse per list.
    priv var _shared_mode: bool                = true
    priv var _pending:     [unsafe *HeaderSet]

    pub fn HeaderSetCache(self, be: *ClangBackend, pool: *ThreadPool, shared: bool) {
        self._be          = be
        self._pool        = pool
        self._shared_mode = shared
    }

    /// The backend whose invocation every set parses on.
    pub fn backend(self) -> *ClangBackend {
        return self._be
    }

    fn op finally (self) {
        for var it = self._sets.begin(); it != self._sets.end(); ++it {
            if it->second != &null {
                @destroy unsafe (it->second as *HeaderSet)
            }
        }

        self._sets.clear()
        for var it = self._codegen.begin(); it != self._codegen.end(); ++it {
            if !is_null_addr(it->second) {
                @destroy it->second
            }
        }

        self._codegen.clear()
    }

    /// The language is part of the key: one header imported as C and as C++
    /// is two parses with two linkages, never one shared set. So is a
    /// header's guard: it decides whether the header is read at all. And
    /// the level the set is parsed at, `words` (HeaderSet::words): the
    /// target's macros, and so what the headers declare, follow it.
    static fn key_of(const headers: [string],
                     c_linkage:     [const u8;],
                     const guards:  [string],
                     const words:   string) -> string {
        var k: string = ""
        if !words.is_empty() {
            k += "@level " + words + "\n"
        }

        for var i: usize = 0; i < headers.size(); ++i {
            if i < guards.size() && !guards[i].is_empty() {
                k += "#if "
                k += guards[i]
                k += "\n"
            }

            if i < c_linkage.size() && c_linkage[i] != 0 {
                k += "c:"
            }

            k += headers[i]
            k += "\n"
        }

        return k
    }

    /// Get-or-mint. Mint enqueues the build. Any thread: PPWalker::_finalize
    /// calls this from the pool (the wave walks files in parallel); `_mu`
    /// covers the map, and the build touches only the set it was given.
    /// `line`: the importing file's `@set_file_target` string, "" for none.
    pub fn request(self,
                   const headers:    [string],
                   c_linkage:        [u8],
                   const guards:     [string],
                   locs:             [SourceRange],
                   const import_dir: string,
                   const line:       string) -> unsafe *HeaderSet {
        return self._request(
            headers,
            c_linkage,
            guards,
            locs,
            import_dir,
            line,
            false,
        )
    }

    /// request; `twin`: asked only as a line list's compile-line parse
    /// (HeaderSet::only_base).
    priv fn _request(self,
                     const headers:    [string],
                     c_linkage:        [u8],
                     const guards:     [string],
                     locs:             [SourceRange],
                     const import_dir: string,
                     const line:       string,
                     twin:             bool) -> unsafe *HeaderSet {
        var words = self._be->file_line_words(line)
        // A line file's list is also parsed at the compile line's level, in
        // the same pass: what only the line's level declares cannot be taken
        // as a function value (HeaderSet::line_only).
        var base: unsafe *HeaderSet = &null
        if !words.is_empty() {
            base = self._request(
                headers,
                c_linkage.copy(),
                guards,
                locs.copy(),
                import_dir,
                "",
                true,
            )
        }

        var key  = HeaderSetCache::key_of(headers, c_linkage, guards, words)
        var lock = kairo::std::LockGuard(self._mu)
        var it   = self._sets.find(kairo::sref(key))
        if it != self._sets.end() {
            if !twin {
                it->second->only_base = false
            }

            return it->second
        }

        var unsafe *hs = unsafe (@create HeaderSet() as unsafe *HeaderSet)
        hs->key         = key.copy()
        hs->headers     = copy_strings(headers)
        hs->c_linkage   = c_linkage
        hs->guards      = copy_strings(guards)
        hs->header_locs = locs
        hs->import_dir  = import_dir.copy()
        hs->words       = words.copy()
        hs->base        = base
        hs->only_base   = twin
        hs->id          = (self._sets.size())
        self._sets.try_emplace(kairo::sref(key), hs)

        if self._shared_mode {
            self._pending.push(hs) // parsed by start_shared, with the others.
            return hs
        }

        self._enqueue_build(hs)
        return hs
    }

    /// Not priv: start_shared's pool task calls it through a captured pointer.
    priv fn _enqueue_build(self, set: unsafe *HeaderSet) {
        var        *be  = self._be
        var unsafe *rec = TimeReport::region("HeaderSets".c_str())
        self._pool->enqueue(
            kairo::SmallFunction<64>(
                fn () |set, be, rec| {
                    var _kt = TimeReport::Worker(rec)
                    set->build(be)
                },
            ),
            HEADER_BUILD_GROUP,
        )
    }

    /// Where a view's spelled header resolves: its importer's directory first,
    /// as that set's quoted -I entry made it, else the spelling itself, which
    /// every set resolves alike through the shared search path. A file there
    /// that is no header (HeaderSet::holds_code) is passed over
    pub static fn resolve_spelling(view: unsafe *HeaderSet, h: string) -> string {
        if view->import_dir.size() > 0 {
            var cand = view->import_dir.copy() + "/" + h
            if llvm::sys::fs::is_regular_file(llvm::Twine(kairo::sref(cand)))
                && !HeaderSet::holds_code(cand) {
                // Lexically normal: `Inputs/../x.h` from one list and `x.h`
                // from another's directory are one file, and must be one
                // union line and one closure key, or the second spelling's
                // lookup finds a path the parse never recorded.
                var norm: llvm::SmallString<256>
                norm.append(kairo::sref(cand))
                llvm::sys::path::remove_dots(&norm, true)
                return string(
                    unsafe ((norm.data() as unsafe *const u8) as *const u8),
                    norm.size(),
                )
            }
        }

        return h
    }

    /// Parse every list request() recorded since the last call
    /// as ONE set, on the pool; each list's set becomes a view of it.
    ///
    /// Driver thread, after a preprocess. The union takes the lists
    /// by key (a stable order), each header once (by resolved path and
    /// linkage; include guards make a repeat a no-op anyway), and each
    /// line's source location from the first list that names it, so a
    /// header error lands on that import. Per-list parses instead
    /// when there is one list, or when one header is
    /// imported both as C and as C++. A union that fails to parse is
    /// _build_union's to split.
    pub fn start_shared(self) {
        var views: [unsafe *HeaderSet]
        {
            var lock = kairo::std::LockGuard(self._mu)
            views = self._pending.copy()
            self._pending.clear()
        }

        // A guarded header is decided by the macros of the headers before
        // it in its own list; in the union other lists' headers come first,
        // so a list with a guard keeps its own parse.
        var guarded = false
        for var i: usize = 0; i < views.size(); ++i {
            if views[i]->has_guard() || views[i]->only_base {
                self._enqueue_build(views[i])
                guarded = true
            }
        }

        if guarded {
            var rest: [unsafe *HeaderSet]
            for var v: unsafe *HeaderSet in views {
                if !v->has_guard() && !v->only_base {
                    rest.push(v)
                }
            }

            views = rest
        }

        // One union per level: a parse has one target, and a set's level
        // decides what its headers declare.
        var levels: [string]
        for var v: unsafe *HeaderSet in views {
            if !(v->words in levels) {
                levels.push(v->words.copy())
            }
        }

        for const *w in levels {
            var same: [unsafe *HeaderSet]
            for var v: unsafe *HeaderSet in views {
                if v->words == *w {
                    same.push(v)
                }
            }

            self._start_union(same)
        }
    }

    /// start_shared for `views`, every one at one level and none guarded.
    priv fn _start_union(self, const group: [unsafe *HeaderSet]) {
        var views = group.copy()
        if views.size() == 0 {
            return
        }

        if views.size() == 1 {
            self._enqueue_build(views[0])
            return
        }

        views.sort_by(
            fn (a: *const (unsafe *HeaderSet), b: *const (unsafe *HeaderSet)) -> Ordering {
                return (*a)->key <=> (*b)->key
            },
        )

        var unsafe *u = self._mint_union(views)
        if u == &null {
            for var v: unsafe *HeaderSet in views {
                self._enqueue_build(v)
            }

            return
        }

        type ViewVec = [unsafe *HeaderSet]
        var unsafe *job = unsafe (@create ViewVec(views.copy()) as unsafe *[unsafe *HeaderSet])

        var        *me  = &self
        var unsafe *rec = TimeReport::region("HeaderSets".c_str())
        self._pool->enqueue(
            kairo::SmallFunction<64>(
                fn () |u, job, me, rec| {
                    var _kt = TimeReport::Worker(rec)
                    me->_build_union(u, *job)
                    if job != &null {
                        @destroy unsafe (job as *[unsafe *HeaderSet])
                    }
                },
            ),
            HEADER_BUILD_GROUP,
        ) // start_shared: the union parse.
    }

    /// The set that parses `views`' lists as one, registered and not yet
    /// built: each header once, in the views' order. Null when one header
    /// is imported both as C and as C++, which one parse cannot give two
    /// linkages. Any thread.
    priv fn _mint_union(self, const views: [unsafe *HeaderSet]) -> unsafe *HeaderSet {
        var u_headers: [string]
        var u_c:       [u8]
        var u_locs:    [SourceRange]
        var seen                     = llvm::StringMap<bool>() // resolved -> c linkage
        for var k: usize = 0; k < views.size(); ++k {
            var unsafe *v = views[k]
            for var i: usize = 0; i < v->headers.size(); ++i {
                var r = HeaderSetCache::resolve_spelling(
                    v,
                    v->headers[i].copy(),
                )

                var c  = i < v->c_linkage.size() && v->c_linkage[i] != 0
                var it = seen.find(kairo::sref(r))
                if it != seen.end() {
                    if it->second != c {
                        return &null
                    }

                    continue
                }

                seen.try_emplace(kairo::sref(r), c)
                u_headers.push(r)
                u_c.push(c as u8)
                var at = SourceRange::invalid()
                if i < v->header_locs.size() {
                    at = v->header_locs[i]
                }

                u_locs.push(at)
            }
        }

        // No guards: a list with one never joins a union (start_shared).
        // One level: start_shared unites the lists of one level only.
        var unsafe *u                  = unsafe (@create HeaderSet() as unsafe *HeaderSet)
        var        no_guards: [string]
        u->words = views[0]->words.copy()
        u->key = "<shared>\n" + HeaderSetCache::key_of(
            u_headers,
            u_c,
            no_guards,
            u->words,
        )

        u->headers     = u_headers
        u->c_linkage   = u_c
        u->header_locs = u_locs
        u->import_dir  = ""        // every quoted header is resolved above.
        var lock = kairo::std::LockGuard(self._mu)
        u->id = (self._sets.size())
        // An earlier union can hold exactly these headers. The map owns each
        // set by its key and frees only what it holds, so this one's key is
        // made its own: ids are never reused, and a key only grows here.
        while self._sets.find(kairo::sref(u->key)) != self._sets.end() {
            u->key += f"<{u->id}>\n"
        }

        self._sets.try_emplace(kairo::sref(u->key), u)
        return u
    }

    /// Builds the union `u` of `views` and makes them its views. Pool thread.
    ///
    /// When the union fails, its diagnostics are dropped and the lists that
    /// hold a header the parse blames (HeaderSet::blamed) are parsed on
    /// their own, each reporting what is wrong as its own parse does. The
    /// other lists are tried as one union again, up to UNION_ROUNDS unions:
    /// a list alone costs one clang AST of everything its headers include,
    /// so a graph of many lists with one bad header must not parse them all
    /// alone. When the parse blames no list or every list, or the rounds
    /// run out, every remaining list is parsed on its own.
    priv fn _build_union(self, first: unsafe *HeaderSet, const views: [unsafe *HeaderSet]) {
        var unsafe *u           = first
        var        left         = views.copy()
        var        round: usize = 1
        while true {
            u->build(self._be)
            if u->ok {
                for var v: unsafe *HeaderSet in left {
                    v->shared = u
                }

                return
            }

            var blamed = u->blamed()
            u->discard_diags()
            var at = llvm::StringMap<u32>() // the union's header -> its index
            for var i: usize = 0; i < u->headers.size(); ++i {
                at.try_emplace(kairo::sref(u->headers[i]), i as u32)
            }

            var alone: [unsafe *HeaderSet]
            var rest:  [unsafe *HeaderSet]
            for var v: unsafe *HeaderSet in left {
                var hit = false
                for var i: usize = 0; i < v->headers.size() && (!hit); ++i {
                    var r = HeaderSetCache::resolve_spelling(
                        v,
                        v->headers[i].copy(),
                    )

                    var it = at.find(kairo::sref(r))
                    hit = (it != at.end()) && (blamed[it->second as usize] != 0)
                }

                if hit {
                    alone.push(v)
                } else {
                    rest.push(v)
                }
            }

            var next: unsafe *HeaderSet = &null
            if alone.size() > 0 && rest.size() > 1 && round < UNION_ROUNDS {
                next = self._mint_union(rest)
            }

            for var v: unsafe *HeaderSet in alone {
                self._enqueue_build(v)
            }

            if next == &null {
                for var v: unsafe *HeaderSet in rest {
                    self._enqueue_build(v)
                }

                return
            }

            u    = next
            left = rest
            round += 1
        }
    }

    fn find(self, const key: string) -> unsafe *HeaderSet {
        var lock = kairo::std::LockGuard(self._mu)
        var it   = self._sets.find(kairo::sref(key))
        if it == self._sets.end() {
            return &null
        }

        return it->second
    }

    pub fn wait_all(self) {
        self._pool->wait_group(HEADER_BUILD_GROUP)
    }

    pub fn all(self, @inout out: [unsafe *HeaderSet]) {
        var lock  = kairo::std::LockGuard(self._mu)
        var first = out.size()
        for var it = self._sets.begin(); it != self._sets.end(); ++it {
            out.push(it->second)
        }

        // By canonical key: the one order independent of which wave thread
        // minted a set first.
        out[first..].sort_by(
            fn (a: *const (unsafe *HeaderSet), b: *const (unsafe *HeaderSet)) || -> Ordering = (*a)->key <=> (*b)->key,
        )
    }

    /// Every set's buffered build diagnostics into `engine`. Sema drains per
    /// importing TU; a run that stops before Sema (a parse error) never
    /// does, and an undrained BufferedDiagSink ICEs when the set dies.
    pub fn drain_all(self, engine: *DiagEngine, sm: *SourceManager) {
        self.wait_all()
        var sets: [unsafe *HeaderSet]
        self.all(&sets)
        for var i: usize = 0; i < sets.size(); ++i {
            sets[i]->drain_diags(engine, sm)
        }
    }

    /// phase B's one PCH for `sets`, in that order, at the level the
    /// feature words `words` add ("" for the compile line's); built on first
    /// request, then shared by every TU that asks for the same list and
    /// level. A TU compiled at a `@set_file_target` level (a line object, a
    /// keyed companion) loads only its level's: the reader refuses a PCH
    /// written with other target features.
    ///
    /// After wait_all(): it reads every set's includes. Built on the pool
    /// while Sema runs when prebuild_codegen_pch() was given the same list;
    /// the driver joins CODEGEN_PCH_GROUP before asking, so a hit is always
    /// a finished build. The cache owns it because each codegen TU's VFS
    /// mounts its bytes without a copy, so they must outlive every TU.
    pub fn codegen_pch(self, sets: [const unsafe *HeaderSet;], const words: string) -> *CodegenPCH {
        var key = words.copy() + "@"
        for var i: usize = 0; i < sets.size(); ++i {
            key += f"{sets[i]->id}-"
        }

        var p: *CodegenPCH? = null
        {
            var lock = kairo::std::LockGuard(self._mu)
            var it   = self._codegen.find(kairo::sref(key))
            if it != self._codegen.end() {
                return it->second
            }

            p       = @create CodegenPCH()
            p->path = f"{HeaderSet::vfs_root()}/pch/codegen-{self._codegen.size()}.pch"
            self._codegen.try_emplace(kairo::sref(key), unwrap!(p))
        }

        // Outside the lock: a 50 ms parse must not stall request()/find()
        // from the threads Sema is running on.
        p->build(self._be, sets, words)
        return p
    }

    /// Reports what the backend rejects in the headers of `sets`, the graph's
    /// sets in graph order, the one header view every codegen TU compiles
    /// against (codegen_pch). Sema checks each set alone, so with two sets or
    /// more a clash between them (two definitions, `int f()` beside `long
    /// f()`, a macro one header defines over a name another declares)
    /// otherwise type-checks clean and fails once per object. One set is
    /// its own view, and a set that failed already reported its errors.
    ///
    /// Driver thread, after wait_all(). Builds the view when the driver did
    /// not start it (prebuild_codegen_pch); a full build then reuses it.
    /// True when it reported the view's errors.
    pub fn report_view(self,
                       sets:   [const unsafe *HeaderSet;],
                       engine: *DiagEngine,
                       sm:     *SourceManager) -> bool {
        if !HeaderSetCache::comparable(sets) {
            return false
        }

        self.wait_codegen_pch()
        var *p = self.codegen_pch(sets, "")
        if p->ok {
            return false
        }

        p->diag.drain_into(engine, sm)
        return true
    }

    /// Whether `sets` can clash with each other: two or more, every one
    /// parsed. One set is its own view, and a set that failed already
    /// reported its errors.
    pub static fn comparable(sets: [const unsafe *HeaderSet;]) -> bool {
        if sets.size() < 2 {
            return false
        }

        for var i: usize = 0; i < sets.size(); ++i {
            if !sets[i]->ok {
                return false
            }
        }

        return true
    }

    /// starts codegen_pch(`sets`, `words`) on the pool, off the critical
    /// path: it then overlaps Sema and the lowerings instead of
    /// running on the driver thread at the start of codegen.
    ///
    /// Driver thread, after wait_all(). `rec` is the region the
    /// build is billed under. The caller joins CODEGEN_PCH_GROUP
    /// before its own codegen_pch() call, which then hits.
    pub fn prebuild_codegen_pch(self,
                                sets:        [const unsafe *HeaderSet;],
                                const words: string,
                                rec:         unsafe *KTimeRecord) {
        var unsafe *job = unsafe (@create Vector<unsafe *HeaderSet>() as unsafe *[unsafe *HeaderSet])
        job->extend_from(sets)
        var unsafe *lv = unsafe (@create string(words.copy()) as unsafe *string)

        var unsafe *me = unsafe &self
        self._pool->enqueue(
            kairo::SmallFunction<64>(
                fn () |me, job, lv, rec| {
                    var _kt = TimeReport::Worker(rec)
                    me->codegen_pch(*job, *lv)
                    @destroy unsafe (job as *[unsafe *HeaderSet])
                    @destroy unsafe (lv as *string)
                },
            ),
            CODEGEN_PCH_GROUP,
        )
    }

    pub fn wait_codegen_pch(self) {
        self._pool->wait_group(CODEGEN_PCH_GROUP)
    }

    pub fn release_all(self) {
        // A build still in flight owns the very clang::CompilerInstance
        // release() destroys. --syntax-only and --preprocess stop before
        // _sema(), which is the only other place phase A is joined, so
        // without this drain the driver tears the instance down underneath
        // the parse thread: a SEGV in ~Preprocessor, or a hang.
        self.wait_all()
        // And the merged PCH a stop before codegen never joined: it reads
        // the sets and parses on the backend's invocation.
        self.wait_codegen_pch()
        var lock = kairo::std::LockGuard(self._mu)
        for var it = self._sets.begin(); it != self._sets.end(); ++it {
            it->second->release() // Final: no revival past here, and any later read is a late use.
        }
    }
}

fn _request_one(cache: *HeaderSetCache, const h: string) -> unsafe *HeaderSet {
    var headers: [string]
    headers.push(h.copy())
    var c:      [u8]
    var guards: [string]
    var locs:   [SourceRange]
    return cache->request(headers, c, guards, locs, "", "")
}

/// all() appends the sets sorted by key, whatever order they were minted
/// in, and leaves what `out` already held in front of them.
pub fn Test() -> i32 {
    // A real backend, never started: shared mode only records the lists,
    // and nothing here parses one.
    var *pool  = @create ThreadPool(1)
    var diag   = DiagEngine()
    var *vfm   = @create VirtualFileManager(&diag)
    var *sm    = @create SourceManager(pool, vfm, &diag)
    var *be    = @create ClangBackend(sm, ClangBackendConfig{})
    var *cache = @create HeaderSetCache(be, pool, true)

    finally {
        @destroy cache
        @destroy be
        @destroy sm
        @destroy vfm
        @destroy pool
    }

    _request_one(cache, "m.h")
    _request_one(cache, "c.h")
    var unsafe *x = _request_one(cache, "x.h")
    _request_one(cache, "a.h")
    _request_one(cache, "q.h")
    _request_one(cache, "b.h")

    var out: [unsafe *HeaderSet]
    out.push(x)
    cache->all(&out)

    var want: [string]
    want.push("a.h\n")
    want.push("b.h\n")
    want.push("c.h\n")
    want.push("m.h\n")
    want.push("q.h\n")
    want.push("x.h\n")
    if out.size() != want.size() + 1 {
        io::println(f"all: {out.size()} sets, expected {want.size() + 1}")
        return 1
    }

    var failed: i32 = 0
    if out[0] != x {
        io::println("all: the set `out` already held moved")
        failed += 1
    }

    for var i: usize = 0; i < want.size(); ++i {
        if out[i + 1]->key != want[i] {
            io::println(
                f"all: position {i + 1} has key '{out[i + 1]->key}', expected '{want[i]}'",
            )

            failed += 1
        }
    }

    return failed
}
