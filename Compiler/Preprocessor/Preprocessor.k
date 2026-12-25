/// --- The Kairo Project ------------------ Preprocessor/Preprocessor.k --- ///
///
///   The preprocessor driver: one streaming pass per file, expanding macros.
///
///   a streaming lexer, via a TokenSource stack. Imports and macro defs are
///   consumed into the TU (never emitted); invocations expand by pushing
///   splice frames the same walk re-enters. FFI imports are skipped; FFI
///   blocks are copied through for the parser.
///
///   Order-dependent macro visibility (C-preprocessor semantics, but scoped
///   and with pub/priv/prot). Token macros may NOT expand into import/macro
///   declarations (enforced at def time + emission backstop); lift by
///   deleting those two checks and routing the kinds back into the walk.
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
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "algorithm"

import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::TranslationUnit::TranslationUnit
import AST::LangItems::builtin_root_name
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Declarations::MacroDecl
import Config::Invocation::CompilerInvocation
import Config::LibraryRoots::BUILTIN_ROOT
import Config::Preprocessor::PreprocessorOptions
import Config::ResourceLayout::ResourceLayout
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Interop::Clang::ClangBackend::ClangBackend
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Lexer::Lexer::Lexer
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Preprocessor::DepScanner::{
    DepGraph,
    DepScanner,
    QualifiedModule,
    ScanRecord,
    sorted_fids,
}
import Preprocessor::FileImportIndex::FileImportIndex
import Preprocessor::MacroTable::{
    MacroEntry,
    MacroTable,
}
import Preprocessor::PPWalker::PPWalker
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Preprocessor::TokenSource::TokenSource
import Preprocessor::WaveExecutor::WaveExecutor
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Support::TimeReport::{
    TimeRegion,
    TimeWorker,
}
import Threading::ThreadPool::ThreadPool
import Token::Token::Token
import Token::TokenBuffer::TokenBuffer
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenKind::TokenKind

pub struct PPResult {
    pub var ok:   bool  = false
    pub var fids: [u32]         ///< entry's transitive graph, sorted ascending.
    /// The builtin module's fid (`builtin/module.k`), or u32::MAX when there
    /// is no builtin root or the prelude is off. Not 0: that is the first
    /// file loaded, which is builtin's module.k when that file is the entry.
    /// Handed out rather than rediscovered: the prelude fold already resolved
    /// it, and sema cannot find it on its own: ModulePath segments are
    /// PreprocessorSymbolTable SymbolIDs, a name domain nothing in Sema can
    /// reach.
    pub var builtin_fid: u32 = u32::MAX
}

/// `to` is `from` or one of the files `from`'s imports reach in
/// `graph`.
priv fn _graph_reaches(graph: *DepGraph, from: u32, to: u32) -> bool {
    var seen        = llvm::DenseSet<u64>()
    var work: [u32]
    work.push(from)
    while !work.is_empty() {
        var f = work.remove(work.size() - 1)
        if f == to {
            return true
        }

        if !seen.insert(f as u64).second {
            continue
        }

        if graph->deps.contains(f) {
            for d in graph->deps[f] {
                work.push(d)
            }
        }
    }

    return false
}

/// A file on an import cycle, lexed and its macros collected ahead of the
/// waves (PreProcessor::_prelex_cycles): the open stream and every token it
/// produced, for _walk_one to replay.
pub struct PrelexedFile {
    var lexer:  *Lexer          = unset_ptr<Lexer>()
    var tokens: unsafe *[Token]
}

pub class PreProcessor {
    priv var _sym:      *PreprocessorSymbolTable
    priv var _macros:   *MacroTable
    priv var _sm:       *SourceManager
    priv var _tcm:      *TokenCacheManager
    priv var _diag:     *DiagEngine
    priv var _pool:     *ThreadPool
    priv var _resolver: *ImportResolver
    priv var _gscope:   *GlobalDisambigTable ///< owns per-fid ASTContext/TU
    priv var _inv:      *CompilerInvocation
    priv var _headers:  *HeaderSetCache?         = null ///< borrowed from CompilerInstance; handed to every walker.
    /// The headers' backend, kept when drop_headers() drops them: a walker
    /// reads the target's predefined macros off it (PPWalker::set_backend).
    priv var _backend: *ClangBackend?      = null
    priv var _opts:    PreprocessorOptions
    /// Fid sets/maps here are keyed `fid as u64`: a u32 key would reserve
    /// u32(-1)/(-2) as DenseMap's empty/tombstone keys. None is iterated
    /// where the order shows (_prelexed only to free it).
    priv var _walked: llvm::DenseSet<u64>
    /// Every fid a preprocess() of this batch scanned, with its edges and
    /// module path (DepScanner::set_known). Driver thread only: written after
    /// each walk, read by the next scan.
    priv var _scanned: DepGraph
    /// What reach() has scanned this batch, followed by its later calls.
    priv var _reach_known: DepGraph
    /// Every file a scan of this batch read, by fid (DepScanner::
    /// set_records): preprocess() replays what reach() read, and a walk
    /// takes its file's ffi imports from it. Written by the scans, on the
    /// driver thread; only read while the waves run.
    priv var _records:   {u32: ScanRecord}
    priv var _walked_mu: kairo::std::SharedMutex // wave tasks are parallel
    /// Toolchain library files a per-file cap cut or refused (--cmax-token-count,
    /// --cmax-file-size-mb), by fid: _report_library_caps says so once per
    /// cap, so a small cap does not spend the user's --cmax-errors on the
    /// library's files before their own file is reported.
    priv var _lib_token_caps: [u32]
    priv var _lib_size_caps:  [u32]
    priv var _lib_caps_mu:    kairo::std::SharedMutex // wave tasks are parallel
    /// The builtin module's scope and fid, and every fid in its own import
    /// closure (the builtin files): the macro prelude. Set by preprocess()
    /// when the real builtin root is folded in; read by _walk_one.
    priv var _prelude_scope: ModulePath
    priv var _prelude_fid:   u32                 = u32::MAX
    priv var _prelude_files: llvm::DenseSet<u64>
    /// Per file that names a wide float type (its keyword, a literal
    /// suffix or its class name): the class files it imports
    /// implicitly (_add_wide_floats). Written before the waves start and
    /// only read while they run (_walk_one).
    priv var _wide_imports: {u32: [u32]}
    /// Per file, the modules it names by full path without an import
    /// (DepGraph::qualified). Written before the waves start and only read
    /// while they run (_walk_one).
    priv var _qualified: {u32: [QualifiedModule]}
    /// The modules only untaken imports reach (DepGraph::untaken), which
    /// the graph leaves out. Written before the waves start and only read
    /// while they run (PPWalker::set_left_out).
    priv var _left_out: {u32}
    /// Files on an import cycle, lexed ahead of the waves. Written before
    /// the waves start and only read while they run (_walk_one).
    priv var _prelexed:       llvm::DenseMap<u64, PrelexedFile>
    priv var _define_storage: [string]                          ///< -D value bytes; load_virtual
    ///  needs them stable for the
    ///  whole compile. reserved
    ///  up front so it never
    ///  reallocates after that.
    priv var _late_define_value: string         ///< define_late's one value
    priv var _late_define_used:  bool   = false

    pub fn PreProcessor(self,
                        sm:         *SourceManager,
                        tcm:        *TokenCacheManager,
                        resolver:   *ImportResolver,
                        pool:       *ThreadPool,
                        diag:       *DiagEngine,
                        gscope:     *GlobalDisambigTable,
                        inv:        *CompilerInvocation,
                        const opts: PreprocessorOptions = PreprocessorOptions(),
                        headers:    *HeaderSetCache? = null) {
        self._headers = headers
        if headers != &null {
            self._backend = unwrap!(headers)->backend()
        }

        self._sym      = @create PreprocessorSymbolTable()
        self._macros   = @create MacroTable()
        self._sm       = sm
        self._tcm      = tcm
        self._resolver = resolver
        self._pool     = pool
        self._diag     = diag
        self._gscope   = gscope
        self._opts     = opts.copy()
        self._inv      = inv
        self._register_defines()
    }

    /// pre-registers `-D NAME[=VALUE]` as parameterless, pub, global-scope
    /// macros before any file is walked. Runs once, from the constructor
    /// not from preprocess(), since preprocess() runs once per input file
    /// and a second registration attempt would just be silently dropped by
    /// MacroTable::register's duplicate check while still reallocating
    /// _define_storage (dangling every buffer load_virtual already handed
    /// out for the first pass).
    ///
    ///        Each value gets its own virtual file (SourceManager::load_virtual)
    ///        so it goes through the SAME lex path a real macro body would,
    ///        rather than hand-building tokens; that's also what gives the
    ///        macro's tokens a real fid/ImmediateTable pair for later diagnostics.
    ///        Bare `-D FOO` (no `=value`) expands to `1`, matching gcc/clang.
    priv fn _register_defines(self) {
        if self._opts.defines.size() == 0 {
            return
        }

        self._define_storage.reserve(self._opts.defines.size())

        for var i: usize = 0; i < self._opts.defines.size(); ++i {
            var raw = self._opts.defines[i].copy()

            var name:  string
            var value: string
            var eq            = raw.find('=')
            if eq? {
                name  = raw[0..eq].copy()
                value = raw[eq + 1..].copy()
            } else {
                name  = raw.copy()
                value = "1"
            }

            if name.is_empty() {
                // An empty name is diagnosed: skipping it would make a typo'd
                // -D look accepted while the macro never existed.
                self._diag->report(
                    DiagID::U006E,
                    f"invalid -D argument '{raw}': expected NAME or NAME=VALUE with a non-empty NAME",
                ).emit()
                continue
            }

            self._define_storage.push(value.copy())
            self._register_define(
                name,
                self._define_storage[self._define_storage.size() - 1],
            )
        }
    }

    /// `NAME` as `-D NAME` would define it (to `1`), after
    /// construction: the driver's macros it decides on only once the
    /// inputs are loaded (__KAIRO_GLOBAL_ALLOCATOR_SET__, a handler's). Must run before
    /// any file is walked, as _register_defines does, or the files
    /// already walked never saw it. The value is a member of its own,
    /// never _define_storage, whose growth would dangle the buffers
    /// already handed to load_virtual; every such macro shares it, so it
    /// is written once and never again.
    pub fn define_late(self, const name: string) {
        if !self._late_define_used {
            self._late_define_used  = true
            self._late_define_value = "1"
        }

        self._register_define(name, self._late_define_value)
    }

    /// One `-D NAME` whose value bytes are `stored` (kept alive by the
    /// caller for the run): its own virtual file, lexed as a macro body.
    priv fn _register_define(self, const name: string, const stored: string) {
        {
            var fid = self._sm->load_virtual(
                Path(f"<command-line>:{name}"),
                unsafe (stored.data() as kairo::std::ConstPtr<u8>),
                stored.size(),
            )

            var *lexer? = self._tcm->open_stream(fid)
            if lexer == &null {
                return
            }

            var *imm = lexer->get_imm_tbl()

            var *tcm_tokens    = @create TokenBuffer<512>()
            var *macro_storage = @create TokenBuffer<512>()
            var src            = TokenSource(lexer)
            while !src.at_eof() {
                var t = src.next()
                if t.kind == TokenKind::TkEof {
                    break
                }

                tcm_tokens->append(t)
                macro_storage->append(t)
            }

            self._tcm->close_stream(fid, tcm_tokens)

            var *ctx = self._gscope->get_or_create_context(
                fid,
                self._sm,
                self._tcm,
                self._diag,
                self._resolver,
                self._inv,
                ModulePath(),
            )

            var *tu? = ctx->tu
            if tu == &null {
                tu = unsafe (ctx->alloc_init_pp_cleanup<TranslationUnit>(
                    ctx,
                    fid,
                    self._gscope,
                ) as *TranslationUnit)

                ctx->tu = tu
            }

            var name_tok = Token()
            name_tok.kind  = TokenKind::LitIdentifier
            name_tok.range = SourceRange::invalid()
            name_tok.imm   = imm->intern_ident_copy(name)

            var *decl = MacroDecl::create(ctx, SourceRange::invalid(), name_tok)

            decl->accepts_params = false

            var *entry = @create MacroEntry()
            entry->decl       = decl
            entry->storage    = macro_storage
            entry->body_len   = (macro_storage->size() as u32)
            entry->name_sym   = self._sym->intern(name.copy())
            entry->scope      = ModulePath() // global: visible from every TU
            entry->source_fid = fid
            entry->visibility = VisibilityKind::Public // MacroTable::find's cross-file check needs it

            self._macros->register_macro(entry)
        }
    }

    fn op finally (self) {
        if !is_null_addr(self._macros) {
            @destroy self._macros
        }

        if !is_null_addr(self._sym) {
            @destroy self._sym
        }
    }

    pub fn get_macro_table(self) -> *MacroTable {
        return self._macros
    }

    pub fn get_symbol_table(self) -> *PreprocessorSymbolTable {
        return self._sym
    }

    /// drops `fid` from the walked set so a later preprocess() will
    /// walk it again.
    ///
    /// _walked is the DAG dedup: within one batch a fid shared by two
    /// inputs is preprocessed once. That is correct for a batch, where
    /// nothing is ever released, and WRONG the moment a fid's
    /// artifacts are torn down: the walk is what creates the
    /// ASTContext and the TranslationUnit, so a released-then-reparsed
    /// fid that is still marked walked comes back with no context at
    /// all and only the diagnostics its importers happened to raise.
    ///
    ///          A fid can stay stable across a release only if the walked set is
    ///          invalidated with it; otherwise a reparse finds its fid still walked
    ///          and gets no context.
    ///
    /// **Note:** ALSO drops this fid's macros. MacroEntry::decl is an obs<MacroDecl>
    /// into the fid's ASTContext, so entries must not outlive it. Leaving
    /// them is worse than a dangling read: register()'s duplicate check
    /// keeps the FIRST entry for a (scope, name) and destroys the later
    /// one, so the next walk's freshly-built macro is discarded in favour
    /// of the stale one and the table converges on all-dangling decls.
    ///
    /// ### Returns
    /// false if `fid` was neither walked nor had macros.
    pub fn forget(self, fid: u32) -> bool {
        var dropped = self._macros->forget_fid(fid)
        self._records.swap_remove(fid) // read from the old text

        var wlock = kairo::std::UniqueLock(self._walked_mu)
        if !self._walked.erase(fid as u64) {
            return dropped > 0
        }

        return true
    }

    /// Live macro entries across all fids. See MacroTable::size.
    fn macro_count(self) -> usize {
        return self._macros->size()
    }

    /// clears the whole walked set. For a full batch reset.
    fn forget_all(self) {
        var wlock = kairo::std::UniqueLock(self._walked_mu)
        self._walked.clear()
        self._records.clear()
    }

    /// every fid `entry_fid`'s own imports reach, itself included:
    /// the scan preprocess() starts with, without the prelude or
    /// --force-include, and without walking anything. For ordering
    /// the batch's inputs before the first walk (CompilerInstance).
    pub fn reach(self, entry_fid: u32) -> {u32} {
        var scanner = DepScanner(
            self._sm,
            self._tcm,
            self._resolver,
            self._sym,
            self._opts.max_import_depth,
        )

        // Every earlier reach's edges are followed, not rescanned. The
        // driver asks this of every input (_kairo_order, and the global
        // allocator check): a fresh scan each time lexed the whole closure
        // once PER INPUT, and 305 inputs sharing one closure spent ~150 s
        // in 1.2 million lexer runs before the first file was compiled.
        // Kept apart from _scanned: an entry here has no module
        // path of its own, and preprocess() must still walk what only this
        // has seen.
        scanner.set_known(&self._reach_known)
        scanner.set_records(&self._records)
        scanner.set_target(self._backend, self._macros)
        var graph = scanner.build_graph(entry_fid, ModulePath())
        while scanner.settle(&graph) { }
        for fid in graph.all_fids {
            if self._reach_known.all_fids.contains(fid) {
                continue
            }

            self._reach_known.add_node(fid, graph.mod_paths[fid])
            self._reach_known.deps[fid] = graph.deps[fid].copy()
        }

        return graph.all_fids.copy()
    }

    /// One diagnostic per cap for the library files it hit (_lib_token_caps,
    /// _lib_size_caps), naming the first by fid. Driver thread, after the walks.
    priv fn _report_library_caps(self) {
        var wlock = kairo::std::UniqueLock(self._lib_caps_mu)
        if self._lib_token_caps.size() > 0 {
            var first = self._lib_token_caps[0]
            for fid in self._lib_token_caps {
                if fid < first {
                    first = fid
                }
            }

            self._diag->report(
                DiagID::S065E,
                f"preprocessor token budget exceeded in {self._lib_token_caps.size()} toolchain library file(s), first '{self._sm->get_filename(first)}' (limit {self._opts.max_token_count}); "
                "raise it with --cmax-token-count=N",
            ).emit()
            self._lib_token_caps.clear()
        }

        if self._lib_size_caps.size() > 0 {
            var first = self._lib_size_caps[0]
            for fid in self._lib_size_caps {
                if fid < first {
                    first = fid
                }
            }

            self._diag->report(
                DiagID::S066E,
                f"{self._lib_size_caps.size()} toolchain library file(s) are over the {self._opts.max_file_size_mb}MB cap, first '{self._sm->get_filename(first)}'; raise it with --cmax-file-size-mb=N",
            ).emit()
            self._lib_size_caps.clear()
        }
    }

    /// true if `fid` has already been walked in this batch.
    fn has_walked(self, fid: u32) -> bool {
        var rlock = kairo::std::SharedLock(self._walked_mu)
        return self._walked.contains(fid as u64)
    }

    /// preprocesses exactly one fid: lex it, walk it, build its
    /// ASTContext and TranslationUnit.
    ///
    /// The unit of work the wave executor dispatches, factored out so
    /// a single file can be re-walked without re-walking the graph
    /// around it (see preprocess_one).
    ///
    /// ### Returns
    /// false if the fid was already walked, too large, or would not lex.
    priv fn _walk_one(self, fid: u32, mod_path: ModulePath) -> bool {
        {
            // claim-on-entry is safe ONLY because execute() runs input files
            // sequentially. if FrontendActions ever parallelize, this needs a
            // per-fid completion latch, not a claimed-set.
            var wlock = kairo::std::UniqueLock(self._walked_mu)
            if !self._walked.insert(fid as u64).second {
                return false
            }
        }

        if self._opts.max_file_size_mb > 0 {
            // compare exact bytes, not truncated MB: a 1.9MB file under a
            // 1MB cap would otherwise round down to size_mb=1, and 1 > 1
            // is false so the cap silently wouldn't fire until 2x over.
            var size_bytes = self._sm->get_file_size(fid)
            var max_bytes  = (self._opts.max_file_size_mb as usize) * 1024 * 1024
            if size_bytes > max_bytes {
                if ResourceLayout::is_library_file(
                    self._inv,
                    self._sm->get_filename(fid),
                ) {
                    var llock = kairo::std::UniqueLock(self._lib_caps_mu)
                    self._lib_size_caps.push(fid)
                    return false
                }

                var size_mb = size_bytes / (1024 * 1024) // display only
                self._diag->report(
                    DiagID::S066E,
                    f"'{self._sm->get_filename(fid)}' is {size_mb}MB, over the {self._opts.max_file_size_mb}MB cap; raise it with --cmax-file-size-mb=N",
                ).emit()
                return false
            }
        }

        // Slot setup plus contention on TokenCacheManager::_lex_mu, which
        // every file in the wave serializes through. If this is anything but
        // noise, the wave is queueing on that one mutex and widening the pool
        // will not help. NOT lex time: see Lexer::next, which bills "Lex".
        var lexer:  *Lexer?         = null
        var replay: unsafe *[Token] = &null
        var pit                     = self._prelexed.find(fid as u64)
        if pit != self._prelexed.end() {
            // Opened, lexed and its macros registered by _prelex_cycles.
            lexer  = pit->second.lexer
            replay = pit->second.tokens
        } else {
            var _tl = TimeRegion("Open")
            lexer = self._tcm->open_stream(fid)
        }

        if lexer == &null {
            kairo::Logger::error(
                kairo::Logger::Stage::Preprocessor,
                f"PP: stream open failed fid={fid}",
            )

            return false
        }

        var *ctx = self._gscope->get_or_create_context(
            fid,
            self._sm,
            self._tcm,
            self._diag,
            self._resolver,
            self._inv,
            mod_path,
        )

        // Re-intern the module path's leaf into this file's imm space. The
        // path is spelled in the PP symbol table; the parser's synthesized
        // ModuleDecl name token needs an imm, and the two are different name
        // domains (see ASTContext::module_leaf_imm).
        if ctx->module_leaf_imm == u32::MAX && ctx->module_base.segments.size() > 0 {
            var *segs = &ctx->module_base.segments
            var unsafe *leaf = self._sym->resolve(
                (*segs)[segs->size() - 1].name,
            )

            var *imms? = ctx->get_imm_table()
            if leaf != &null && imms != &null {
                ctx->module_leaf_imm = imms->intern_ident_copy(*leaf)
            }
        }

        var *tu? = ctx->tu
        if tu == &null {
            tu = unsafe (ctx->alloc_init_pp_cleanup<TranslationUnit>(
                ctx,
                fid,
                self._gscope,
            ) as *TranslationUnit)

            ctx->tu = tu
        }

        var *walker = @create PPWalker(
            fid,
            unwrap!(lexer),
            ctx,
            unwrap!(tu),
            self._macros,
            self._resolver,
            self._sym,
            self._sm,
            self._tcm,
            &*self._diag,
            self._opts.copy(),
            mod_path,
            self._headers,
        )

        finally {
            @destroy walker
        }

        walker->set_backend(self._backend)
        walker->set_invocation(self._inv)
        walker->set_left_out(&self._left_out)
        self._known_ffi(walker, fid)
        var library = self._mark_library(walker, fid)
        if self._prelude_fid != u32::MAX && !self._prelude_files.contains(fid as u64) {
            walker->set_prelude_scope(self._prelude_scope)
        }

        if replay != &null {
            walker->set_replay(replay)
            walker->assume_macros_known()
        }

        walker->run()
        if library && walker->token_budget_tripped() {
            var llock = kairo::std::UniqueLock(self._lib_caps_mu)
            self._lib_token_caps.push(fid)
        }

        var wit = self._wide_imports.get(fid)
        if wit != null {
            for var i: usize = 0; i < wit->size(); ++i {
                walker->add_implicit_import((*wit)[i])
            }
        }

        var qit = self._qualified.get(fid)
        if qit != null {
            for var i: usize = 0; i < qit->size(); ++i {
                walker->add_implicit_import(
                    (*qit)[i].fid,
                    (*qit)[i].path,
                    &(*qit)[i].extra_fids,
                )
            }
        }

        return true
    }

    /// Folds builtin::num::<`leaf>` (an f256 / f512 class file) into the
    /// graph for `users`, the files the scan saw name its type. The graph
    /// edge orders the walk; _walk_one then gives each user a prelude-shaped
    /// wildcard import of the file (PPWalker::add_implicit_import), whose
    /// edge orders Sema: the class's N binds its lang item and the
    /// builtin's lang_decl before the user is typed. A builtin file gets
    /// neither: it imports what it uses, and the engine files' edge to the
    /// class would close a cycle (the class imports them).
    priv fn _add_wide_floats(self,
                             scanner:     *DepScanner,
                             graph:       *DepGraph,
                             const root:  string,
                             const dir:   string,
                             const leaf:  string,
                             const users: {u32}) {
        if users.size() == 0 {
            return
        }

        var bsym         = self._sym->intern(builtin_root_name())
        var takes: [u32]
        for f in users {
            var mp = graph->mod_paths.get(f)
            if mp != null && mp->segments.size() > 0 && mp->segments[0].name == bsym {
                continue
            }

            takes.push(f)
        }

        if takes.size() == 0 {
            return
        }

        var segs: [string]
        segs.push(root.copy())
        segs.push(dir.copy())
        segs.push(leaf.copy())
        var w_fid = scanner->add_module_dependency(segs, graph)
        if w_fid == u32::MAX {
            return
        }

        for var i: usize = 0; i < takes.size(); ++i {
            if takes[i] == w_fid {
                continue
            }

            graph->add_edge(takes[i], w_fid)
            self._wide_imports[takes[i]].push(w_fid)
        }
    }

    /// Every file of an import cycle's group (DepGraph::cycle_groups),
    /// opened, lexed in full and its macro definitions registered BEFORE any
    /// file is walked (PPWalker::collect_macros). The waves walk an importee
    /// before its importer, and on a cycle one import always points the
    /// other way: without this, the file walked first expanded none of the
    /// macros of a file it imports. With it every file of the group sees
    /// every macro the group defines, in either direction and whatever the
    /// walk order; the macros of files the group imports from outside it are
    /// registered before any member walks (DepGraph::order_cycle_groups).
    /// Files off every cycle are untouched: lexed once, walked once.
    priv fn _prelex_cycles(self, graph: *DepGraph, const groups: [[u32]]) {
        for var c: usize = 0; c < groups.size(); ++c {
            var *cyc = &groups[c]
            for var i: usize = 0; i < cyc->size(); ++i {
                var fid = (*cyc)[i]
                if self._prelexed.contains(fid as u64) {
                    continue
                }

                {
                    var rlock = kairo::std::SharedLock(self._walked_mu)
                    if self._walked.contains(fid as u64) {
                        continue
                    }
                }

                // Over the size cap: the walk reports it and stops there.
                if self._opts.max_file_size_mb > 0
                    && self._sm->get_file_size(
                        fid,
                    ) > (self._opts.max_file_size_mb as usize) * 1024 * 1024 {
                    continue
                }

                var *lexer? = self._tcm->open_stream(fid)
                if lexer == &null {
                    continue
                }

                type TokenVec = [Token]
                var unsafe *toks = unsafe (@create TokenVec() as unsafe *[Token])
                var        t     = Token()
                while lexer->next(&t) {
                    toks->push(t)
                }

                var mp = graph->mod_paths[fid].copy()
                var *ctx = self._gscope->get_or_create_context(
                    fid,
                    self._sm,
                    self._tcm,
                    self._diag,
                    self._resolver,
                    self._inv,
                    mp,
                )

                var *tu? = ctx->tu
                if tu == &null {
                    tu = unsafe (ctx->alloc_init_pp_cleanup<TranslationUnit>(
                        ctx,
                        fid,
                        self._gscope,
                    ) as *TranslationUnit)

                    ctx->tu = tu
                }

                var *walker = @create PPWalker(
                    fid,
                    unwrap!(lexer),
                    ctx,
                    unwrap!(tu),
                    self._macros,
                    self._resolver,
                    self._sym,
                    self._sm,
                    self._tcm,
                    &*self._diag,
                    self._opts.copy(),
                    mp,
                    self._headers,
                )

                walker->set_backend(self._backend)
                walker->set_invocation(self._inv)
                self._known_ffi(walker, fid)
                self._mark_library(walker, fid)
                walker->set_replay(toks)
                walker->collect_macros()
                @destroy walker
                var pf = PrelexedFile{}
                pf.lexer                   = lexer
                pf.tokens                  = toks
                self._prelexed[fid as u64] = pf
            }
        }
    }

    /// Tell `walker` when `fid` is a toolchain library file under a token cap,
    /// on every walk of it: _walk_one records the trip, no walk reports it.
    priv fn _mark_library(self, walker: *PPWalker, fid: u32) -> bool {
        var library = self._opts.max_token_count > 0
            && ResourceLayout::is_library_file(
                self._inv,
                self._sm->get_filename(fid),
            )

        walker->set_library_file(library)
        return library
    }

    /// What the scans read of `fid`'s ffi imports, for its walker.
    priv fn _known_ffi(self, walker: *PPWalker, fid: u32) {
        var *r? = self._records.get(fid)
        if r != null {
            walker->set_imports_ffi(unwrap!(r)->imports_ffi)
        }
    }

    /// re-walks ONE fid, leaving the rest of the import graph alone.
    ///
    /// The single-file reparse path. No DepScanner, no wave executor,
    /// no graph: just this file's own lex + walk, against the macro
    /// and symbol tables the rest of the graph already populated.
    ///
    ///          DELIBERATELY PARTIAL. The imports of `fid` are NOT re-resolved
    ///          or re-walked. If the edit added an import, the target is not
    ///          pulled in and names from it will not resolve; report it rather
    ///          than assume a full preprocess happened. Callers that need the
    ///          graph re-examined must run preprocess() instead.
    ///
    /// **Precondition:** `fid` must have been forgotten first (CompilerInstance::invalidate
    /// does this), otherwise the walked-set check refuses and this is a
    /// no-op returning false.
    ///
    /// `anew`: the files may have changed since the graph was resolved (a
    /// language server's live check), so this walk resolves its imports afresh.
    /// That reads the search directories again: once does for all the files
    /// one edit re-walks.
    pub fn preprocess_one(self, fid: u32, const mod_path: ModulePath, anew: bool = true) -> bool {
        if anew {
            self._resolver->forget_answers()
        }

        var walked = self._walk_one(fid, mod_path.copy())
        self._report_library_caps()
        return walked
    }

    /// The `import` in `from` that names `to`, as the walk recorded it,
    /// or an invalid range when there is none.
    priv fn _import_range(self, from: u32, to: u32) -> SourceRange {
        var *ctx? = self._gscope->get_context(from)
        if ctx == &null || ctx->tu == &null {
            return SourceRange::invalid()
        }

        var *tu? = ctx->tu
        for var i: usize = 0; i < unwrap!(tu)->import_edges.size(); ++i {
            var *e = unwrap!(tu)->import_edges.get(i)
            if is_null_addr(e) || e->target_fid != to || e->decl == &null {
                continue
            }

            return unwrap!(e->decl)->range
        }

        return SourceRange::invalid()
    }

    /// An import cycle (modules.mdx, Circular Dependencies). `cyc` is its
    /// files in import order, the last importing the first (DepGraph::
    /// cycles). A cycle compiles, but is warned about (R058W): no module on
    /// it can be read, built or tested without the others. -fno-import-
    /// cycles makes it an error (R058E), which stops the build after parse.
    /// The diagnostic is at the import that closes it (the one the scan
    /// met with its target still open), and each edge of the cycle gets a
    /// note at its own import, so the whole loop reads off it. No fix-it
    /// for a real cycle: which import to drop, or what to move into a third
    /// module, is a design call. A self-import is the exception: it only
    /// closes the cycle, and the fix-it removes it.
    priv fn _report_cycle(self, const cyc: [u32]) {
        var n = cyc.size()
        if n == 0 {
            return
        }

        // A cycle through the builtin root is the builtin's own, and allowed:
        // a builtin file that names a lang item module.k declares (alloc.k's
        // `T?` needs Null) imports the root back. Once a container in the
        // prelude imports such a file, every compile would carry the warning
        // about a library the user cannot change. No user file closes one: the
        // root imports none.
        for var i: usize = 0; i < n; ++i {
            if self._prelude_fid != u32::MAX && (cyc)[i] == self._prelude_fid {
                return
            }
        }

        // The same holds for a cycle that stays inside the builtin library:
        // a slice's `to_vec()` returns the vector whose file imports the
        // slice. Told by directory, since a builtin file compiled as the
        // entry has no prelude to be the closure of.
        if !self._opts.root_dir(BUILTIN_ROOT).is_empty() {
            var root = Path::real_path_of(self._opts.root_dir(BUILTIN_ROOT))
            if !root.ends_with("/") {
                root += "/"
            }

            var own = true
            for var i: usize = 0; i < n && own; ++i {
                own = Path::real_path_of(self._sm->get_filename((cyc)[i])).starts_with(
                    root,
                )
            }

            if own {
                return
            }
        }

        var path = ""
        for var i: usize = 0; i < n; ++i {
            path += Path::filename_of(self._sm->get_filename((cyc)[i]))
            path += " -> "
        }

        path += Path::filename_of(self._sm->get_filename((cyc)[0]))
        var last   = (cyc)[n - 1]
        var first  = (cyc)[0]
        var at     = self._import_range(last, first)
        var forbid = self._opts.import_cycles == 0
        var head   = f"import cycle: {path}"
        if n == 1 {
            head = f"'{Path::filename_of(self._sm->get_filename(first))}' imports itself"
        }

        var msg = f"{head}; import cycles are disabled (-fno-import-cycles)"
        if !forbid {
            msg = f"{head}; a cycle hinders maintainability: no module on it can be read, built or tested without the others"
        }

        var b = self._diag->report(
            if (forbid) => (DiagID::R058E) else => DiagID::R058W,
            at.start,
            msg.copy(),
        )

        b.first(at, "this import closes the cycle")
        if n > 1 {
            for var i: usize = 0; i < n; ++i {
                var a = (cyc)[i]
                var t = (cyc)[(i + 1) % n]
                var r = self._import_range(a, t)
                b.note(
                    r.start,
                    f"'{Path::filename_of(self._sm->get_filename(a))}' imports '{Path::filename_of(self._sm->get_filename(t))}' here",
                )
            }
        }

        if n == 1 {
            // A file sees its own declarations without importing itself, so
            // the import does nothing but close the cycle: drop it.
            b.remove(
                at,
                "remove the import; a file sees its own declarations without one",
            )
        } else {
            b.note(
                "move the declarations the modules share into a third module that each of them imports",
            )
        }

        b.emit()
    }

    /// no ffi header is handed to clang from here on: a walk records
    /// the header list and builds no HeaderSet. For --syntax-only,
    /// which never reaches the Sema that reads one; the cache
    /// stays the CompilerInstance's.
    pub fn drop_headers(self) {
        self._headers = &null
    }

    pub fn preprocess(self, entry_fid: u32, const entry_path: ModulePath) -> PPResult {
        var out = PPResult()

        // Timed inside DepScanner::build_graph, not wrapped here: hoisting the
        // graph out of a timing block would cost a default-construct plus a
        // copy-assign of five maps on every TU, and pessimizing the compiler
        // to measure the compiler is a bad trade.
        var scanner = DepScanner(
            self._sm,
            self._tcm,
            self._resolver,
            self._sym,
            self._opts.max_import_depth,
        )

        // What an earlier input of the batch scanned (every input reaches
        // builtin) is followed through the edges recorded then, not rescanned.
        scanner.set_known(&self._scanned)
        scanner.set_records(&self._records)
        scanner.set_target(self._backend, self._macros)
        var graph = scanner.build_graph(entry_fid, entry_path)

        // The PRELUDE: every TU behaves as though it wrote `import builtin::*`
        // before its first token. Folded HERE, beside --force-include, for the
        // same reason: the graph has to reach it before the walk, or sema asks
        // for a lang item that was never parsed.
        //
        // Resolved as a MODULE, not a path: the resolver answers with the
        // canonical `builtin` segments, which is what the lang-item fill keys
        // on. A custom --prelude REPLACES it (a plain file, folded like a
        // force-include); --no-builtins and --freestanding turn it off; and a
        // builtin file reached as the entry is part of its own prelude, so
        // it gets no edge to the root.
        if !self._opts.no_builtins {
            var p_fid: u32 = u32::MAX
            if self._opts.prelude_path.size() > 0 {
                p_fid = self._sm->load_file(Path(self._opts.prelude_path))
                if p_fid != u32::MAX && p_fid != entry_fid {
                    scanner.add_root_dependency(p_fid, &graph)
                }
            } else {
                var segs: [string]
                segs.push(builtin_root_name())
                p_fid = scanner.add_module_dependency(segs, &graph)
                // Only the real builtin module is reported: a custom --prelude
                // is a file, not the lang-item root, and sema must not read
                // lang items out of it.
                if p_fid != u32::MAX {
                    out.builtin_fid     = p_fid
                    self._prelude_fid   = p_fid
                    self._prelude_scope = graph.mod_paths[p_fid].copy()
                }
            }

            // An entry the prelude already reaches is a builtin file: it is
            // part of the prelude, as every builtin file of an ordinary
            // build is, and an edge back to the root would close a cycle
            // the scan never saw (the walk would then never reach either).
            if p_fid != u32::MAX
                && p_fid != entry_fid
                && !_graph_reaches(&graph, p_fid, entry_fid) {
                graph.add_edge(entry_fid, p_fid)
            }
        }

        // --force-include: fold each file (and its own transitive imports) into
        // the graph at global scope, as if this TU implicitly wrote
        // `import <file>::*;` before its own first token. load_file() already
        // reports U001F (fatal) on a missing/unreadable path, so a u32(-1)
        // return needs no diagnostic of its own here just skip it.
        for *path_str in self._opts.force_includes {
            var fi_fid = self._sm->load_file(Path(*path_str))
            if fi_fid == u32::MAX || fi_fid == entry_fid { // self-include: a no-op, not a self-edge
                continue
            }

            scanner.add_root_dependency(fi_fid, &graph)
            graph.add_edge(entry_fid, fi_fid)
        }

        // The modules the graph adds for what a file uses without an import
        // (alloc.k, the wide floats), then the untaken imports a Kairo macro
        // may take after all (DepScanner::settle), until neither adds a
        // file: a file either adds may need the other.
        while true {
            // `@create` / `@destroy`: alloc.k's create / destroy, with no
            // import written. The graph must reach alloc.k for sema to type it
            // (and fill its lang items) before the file using the sugar; the
            // edge binds no name, and the driver's matching ImportEdge is
            // nameless too (AllocSugarDesugar). Before the macro-prelude block
            // below, so alloc.k gets its own edge to the builtin root there.
            if !self._opts.no_builtins
                && self._opts.prelude_path.size() == 0
                && graph.alloc_sugar.size() > 0 {
                var asegs: [string]
                asegs.push(builtin_root_name())
                asegs.push("base")
                asegs.push("alloc")
                var users: [u32]
                for f in graph.alloc_sugar {
                    users.push(f)
                }

                var a_fid = scanner.add_module_dependency(asegs, &graph)
                if a_fid != u32::MAX {
                    for var ui: usize = 0; ui < users.size(); ++ui {
                        if users[ui] != a_fid {
                            graph.add_edge(users[ui], a_fid)
                        }
                    }
                }
            }

            // `f256` / `f512`: num/f256_t.k and num/f512_t.k, which the
            // builtin root does not re-export, for the files that name one;
            // `f128`: num/f128_ext.k, its methods (sqrt and fma run the engine);
            // `f8e4m3` / `f8e5m2`: num/Float8.k, their classes.
            self._wide_imports.clear()
            if !self._opts.no_builtins && self._opts.prelude_path.size() == 0 {
                self._add_wide_floats(
                    &scanner,
                    &graph,
                    builtin_root_name(),
                    "num",
                    "f256_t",
                    graph.f256_users,
                )

                self._add_wide_floats(
                    &scanner,
                    &graph,
                    builtin_root_name(),
                    "num",
                    "f512_t",
                    graph.f512_users,
                )

                self._add_wide_floats(
                    &scanner,
                    &graph,
                    builtin_root_name(),
                    "num",
                    "f128_ext",
                    graph.f128_users,
                )

                self._add_wide_floats(
                    &scanner,
                    &graph,
                    builtin_root_name(),
                    "num",
                    "Float8",
                    graph.f8_users,
                )
            }

            if !scanner.settle(&graph) {
                break
            }
        }

        if !graph.depth_exceeded_path.is_empty() {
            self._diag->report(
                DiagID::R019E,
                f"import depth limit ({self._opts.max_import_depth}) exceeded at '{graph.depth_exceeded_path}'; raise it with --cmax-import-depth=N",
            ).emit()
        }

        // An import the walk only resolves leaves its module out of the
        // graph; one the walk then reads in a live branch would be an edge
        // to a file never walked (PPWalker::_handle_import reports it).
        self._left_out.clear()
        for *u in graph.untaken {
            if !u->revived && !(u->to_fid in graph.all_fids) {
                self._left_out.insert(u->to_fid)
            }
        }

        // The macro prelude needs the builtin root WALKED before any file
        // that may expand one of its macros, and the graph above only has
        // the entry's edge to it. Every other file outside the builtin
        // root's own closure gets one too; a builtin file never does, or a
        // builtin import of it would close a cycle.
        if self._prelude_fid != u32::MAX && graph.all_fids.contains(self._prelude_fid) {
            self._prelude_files.clear()
            var work: [u32]
            work.push(self._prelude_fid)
            while !work.is_empty() {
                var f = work.remove(work.size() - 1)
                if !self._prelude_files.insert(f as u64).second {
                    continue
                }

                if graph.deps.contains(f) {
                    for d in graph.deps[f] {
                        work.push(d)
                    }
                }
            }

            for fid in graph.all_fids {
                if self._prelude_files.contains(fid as u64) {
                    continue
                }

                graph.add_edge(fid, self._prelude_fid)
            }
        }

        self._qualified.clear()
        for fid in graph.all_fids {
            var q = graph.qualified.get(fid)
            if q == null {
                continue
            }

            for var i: usize = 0; i < q->size(); ++i {
                var m = QualifiedModule{}
                m.fid  = (*q)[i].fid
                m.path = (*q)[i].path.copy()
                for const *f in (*q)[i].extra_fids {
                    m.extra_fids.push(*f)
                }

                self._qualified[fid].push(m)
            }
        }

        var groups = graph.cycle_groups()
        graph.name_group_cycles(groups)
        graph.order_cycle_groups(groups)
        self._prelex_cycles(&graph, groups)

        // The scan resolved every import through the same resolver, so its
        // directory sweeps found nearly every module-name collision there
        // is; reported here, before the walk, they would otherwise go to
        // whichever walk of the first wave asked first.
        FileImportIndex::report_collisions(self._resolver, self._diag)

        var executor          = WaveExecutor(self._pool)
        var dispatched: usize = 0
        {
            // One region, not a Wave/walk pair. The driver's time here is the
            // wave's LATENCY (dispatch + dependency stalls); each worker bills
            // its file's walk as WORK to the same record. par is then exactly
            // the parallelism the import DAG allowed, which is the only thing
            // anyone wants to know about a wave scheduler.
            var        _te   = TimeRegion("Walk")
            var unsafe *wrec = _te.record()

            // Every file of the graph is registered by now (the scan loaded
            // it); from here workers lex over the VFM unlocked.
            self._sm->begin_walk()
            finally {
                self._sm->end_walk()
            }

            dispatched = executor.run(
                &graph,
                fn(fid: u32, mod_path: ModulePath) {
                    var _tw = TimeWorker(wrec)
                    _tw.units(self._sm->get_file_size(fid) as u64, "B".c_str())
                    self._walk_one(fid, mod_path)
                },
                self._diag,
                self._sm,
            )
        }

        for var c: usize = 0; c < graph.cycles.size(); ++c {
            self._report_cycle(graph.cycles[c])
        }

        // The replayed tokens were copied into each walk's output; the lexers
        // went with their streams (close_stream).
        for var it = self._prelexed.begin(); it != self._prelexed.end(); ++it {
            if it->second.tokens != &null {
                @destroy unsafe (it->second.tokens as *[Token])
            }
        }

        self._prelexed.clear()
        self._report_library_caps()

        // A file the waves never reached was never walked, so it is never
        // parsed or compiled. The scan drops (and reports) every edge that
        // would close a cycle, so this is a scanner bug if it fires, but it
        // is reported, not ignored: dropping a file and exiting 0 would lose
        // both files of an import cycle without a word. A walk cut at the
        // depth limit strands its last files on imports the cut dropped; the
        // limit's R019E already says so.
        if dispatched < graph.all_fids.size() && graph.depth_exceeded_path.is_empty() {
            var lost = ""
            for fid in sorted_fids(graph.all_fids) {
                if !executor.stranded(fid) {
                    continue
                }

                lost = self._sm->get_filename(fid)
                break
            }

            self._diag->report(
                DiagID::I003E,
                f"{graph.all_fids.size() - dispatched} file(s) of the import graph were never preprocessed (first: '{lost}'); the graph has a cycle the dependency scan did not break",
            ).emit()
        }

        // Recorded for the next input's scan. A fid already known keeps its
        // first entry: this graph followed it from there.
        for fid in graph.all_fids {
            if self._scanned.all_fids.contains(fid) {
                continue
            }

            self._scanned.add_node(fid, graph.mod_paths[fid])
            self._scanned.deps[fid] = graph.deps[fid].copy()
        }

        out.ok = !self._diag->has_fatal()
        out.fids.reserve(graph.all_fids.size())
        for fid in graph.all_fids {
            out.fids.push(fid)
        }

        out.fids.sort()
        return out
    }
}
