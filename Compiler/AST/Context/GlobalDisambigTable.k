/// --- The Kairo Project ------------- AST/Context/GlobalDisambigTable.k --- ///
///
///   Global symbol table aggregating DisambigTable instances from all indexed
///   files. Used for cross-file symbol resolution before parsing.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE.txt
///   SPDX-License-Identifier: Apache-2.0 WITH KAIRO-RUNTIME-EXCEPTION
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h";
ffi "c++" import "llvm/ADT/STLExtras.h";
import AST::Context::ASTContext::*;
import AST::LangItems::*;    // WellKnownDecls: storage only; the fill is Sema's
import Driver::TUStage::*;   // standalone enum; no cycle
import Resolution::ModulePath::*;
import AST::Context::CanonicalTypes::*;
import AST::Context::InstantiationRegistry::*;
import AST::Context::TupleRecords::*;
import AST::Context::DeclContext::*;
import AST::Node::Base::*;

/// Aggregates all file-level DisambigTable instances for cross-file lookup.
/// Owns all ASTContext instances created during the index phase.
/// Read-only after all files are registered.
class GlobalDisambigTable {
    /// Entry in the global scope table, one per indexed file.
    
    struct GlobalScopeEntry {
        pub var fid:      u32;
        pub var ctx:      own::<ASTContext>;
        pub var hoisted:  obs::<DisambigTable>;  // points into ctx
        pub var mod_path: ModulePath;
    }

    /// THE canonical type store for the whole build. Deliberately NOT per-fid:
    /// Type::canonical's invariant is that `a->canonical == b->canonical` IS
    /// type identity, and monomorphization keys on it. A per-fid store makes
    /// that false the moment two TUs both name `Foo`, which is the common case.
    /// Owns its own arena so canonicals outlive any one fid's ast_alloc reset.
    priv var _types:     CanonicalTypeStore;
    /// fid -> entry, the fid WIDENED to u64: lookups take it unguarded and
    /// u32(-1) is DenseMap<u32>'s empty key. Filled under _mu by TU setup,
    /// which may run in parallel, so neither bucket nor insertion order
    /// means anything: everything that walks it (all_fids, dump) sorts by
    /// fid on the way out.
    priv var _by_fid:    llvm::DenseMap::<u64, GlobalScopeEntry>;
    priv var _mu:        std::SharedMutex;
    priv var _instances: InstantiationRegistry;

    /// The lang items, ONE table for the build. Per-TU storage was the bug it
    /// replaces: every TU re-bound them by unqualified name from its own root,
    /// so a file that never mentioned `Vector` had no handle to it and one that
    /// declared its own shadowed the real one.
    ///
    /// STORAGE only. The fill lives in Sema (NameResolution), because it needs
    /// NameLookup and DeclName; putting it here would make AST depend on
    /// Sema. This layer owns the table, the builtin fid, and the guarantee that
    /// the fill runs once.
    priv var _well_known: WellKnownDecls;
    priv var _builtin_fid: u32  = 0;    ///< 0 = no builtin root this build.
    /// Every fid under the builtin root, the root included. NOT a bool latch:
    /// the lang items are filled by whichever builtin TU DECLARES each one,
    /// because a leaf is type-resolved before the root that re-exports it.
    priv var _builtin_fids: set::<u32>;
    /// The tuple patterns, ONE set for the build (TupleRecords): a tuple
    /// written in two TUs must be one record, as a lang item is one decl.
    priv var _tuples: TupleRecords;

    fn GlobalDisambigTable(self) {
        self._by_fid.reserve(128);
    }

    fn op delete (self) {
        for var it = self._by_fid.begin(); it != self._by_fid.end(); ++it {
            if it->second.ctx != &null {
                std::destroy(it->second.ctx);
            }
        }
    }

    // --- Registration (index phase) ------------------------------------------
    
    /// PP-time: creates the ctx if absent. Does NOT index: the tokens don't exist yet.
    fn get_or_create_context(
        self,
        fid:       u32,
        sm:       *SourceManager,
        tcm:      *TokenCacheManager,
        diag:     *DiagEngine,
        resolver: *ImportResolver,
        ci:       *CompilerInvocation,
        mod_path:  ModulePath
    ) -> *ASTContext {
        {
            var rlock = std::SharedLock(self._mu);
            var it = self._by_fid.find(static_cast::<u64>(fid));
            if it != self._by_fid.end() { return it->second.ctx; }
        }

        var ctx = std::create::<ASTContext>(fid, sm, tcm, diag, resolver, ci);
        ctx->module_base = mod_path;

        var lock = std::LockGuard(self._mu);
        var it2 = self._by_fid.find(static_cast::<u64>(fid));
        if it2 != self._by_fid.end() {   // lost the race
            std::destroy(ctx);
            return it2->second.ctx;
        }

        var entry: GlobalScopeEntry;
        entry.fid      = fid;
        entry.ctx      = ctx;
        entry.hoisted  = &null;          // set by finish_index
        entry.mod_path = mod_path;
        self._by_fid.try_emplace(static_cast::<u64>(fid), entry);
        return ctx;
    }

    /// \brief releases \p fid's artifacts at \p from and every later stage.
    ///
    /// \details Delegates to ASTContext::release_from, which runs registered
    ///          destructors and resets the arenas at or after that stage. The
    ///          context itself survives unless \p from is Preprocessing or
    ///          earlier, in which case it is destroyed and the entry erased
    ///          the PP is what created it.
    ///
    ///          Idempotent: releasing at or above an already-released level is
    ///          a no-op, and an unknown fid returns false rather than faulting.
    fn release_from(self, fid: u32, from: TUStage) -> bool {
        var lock = std::LockGuard(self._mu);
        var it = self._by_fid.find(static_cast::<u64>(fid));
        if it == self._by_fid.end() { return false; }
        if it->second.ctx == &null  { return false; }

        it->second.ctx->release_from(from);

        if from <= TUStage::Preprocessing {
            std::destroy(it->second.ctx);
            self._by_fid.erase(it);
        } else if from <= TUStage::Parsing {
            // hoisted lived in the context's index_alloc and release_from
            // cleared the pointer; drop our cached copy so get_scope() cannot
            // hand out a stale table.
            it->second.hoisted = &null;
        }

        return true;
    }

    /// parse-time, step 1 of 2: claims \p fid for indexing.
    ///
    /// \details the Index-mode parser (ASTParse, constructed by the DRIVER
    ///          this module cannot import Parser without a cycle) runs
    ///          between begin_index and finish_index:
    ///
    ///            var ctx = gs->begin_index(fid);
    ///            if ctx != null {
    ///                ASTParse(ctx, null, gs, ParseMode::Index).index();
    ///                gs->finish_index(fid);
    ///            }
    ///
    /// \return the context to index, or null if the fid is unknown (a
    ///         phase-ordering bug PP must have created it) or already
    ///         indexed.
    fn begin_index(self, fid: u32) -> *ASTContext {
        var rlock = std::SharedLock(self._mu);
        var it = self._by_fid.find(static_cast::<u64>(fid));
        if it == self._by_fid.end() { return &null; }
        if it->second.hoisted != &null { return &null; } // already indexed
        return it->second.ctx;
    }

    /// parse-time, step 2 of 2: publishes ctx->hoisted (allocated by the
    /// Index-mode parser's constructor) into the global entry.
    fn finish_index(self, fid: u32) {
        var lock = std::LockGuard(self._mu);
        var it = self._by_fid.find(static_cast::<u64>(fid));
        if it != self._by_fid.end() { it->second.hoisted = it->second.ctx->hoisted; }
    }

    // --- Lookup (parse phase, read-only) -------------------------------------

    fn get_scope(self, fid: u32) -> *DisambigTable {
        var rlock = std::SharedLock(self._mu);
        var it = self._by_fid.find(static_cast::<u64>(fid));
        if it == self._by_fid.end() { return &null; }
        return it->second.hoisted;
    }

    /// The ICE path (CompilerInstance::_flush_for_ice): every context's
    /// buffered sink into \p engine, in fid order, so what each TU reported
    /// before the abort is printed. No lock: the process aborts next, and
    /// the thread that ICE'd may be the one holding it.
    fn drain_sinks_for_ice(self, engine: *DiagEngine) {
        var fids = vec::<u64>();
        for var it = self._by_fid.begin(); it != self._by_fid.end(); ++it { fids.push_back(it->first); }
        libcxx::sort(fids.begin(), fids.end());
        for var i: usize = 0; i < fids.size(); ++i {
            var it = self._by_fid.find(fids[i]);
            if it == self._by_fid.end() { continue; }
            var ctx: *ASTContext = it->second.ctx;
            if ctx != &null { ctx->diag_sink.drain_into(engine, ctx->sm); }
        }
    }

    fn get_context(self, fid: u32) -> *ASTContext {
        var rlock = std::SharedLock(self._mu);
        var it = self._by_fid.find(static_cast::<u64>(fid));
        if it == self._by_fid.end() { return &null; }
        return it->second.ctx;
    }

    /// Looks up an unqualified name in a specific file's scope.
    fn lookup_in(self, fid: u32, name: string) -> LookupResult {
        var scope = self.get_scope(fid);
        if scope == &null { return LookupResult::not_found(); }
        return scope->lookup_existing(name);
    }

    /// Cross-file qualified lookup. Caller resolves the fid from ImportProcessor,
    /// then walks remaining segments in that file's DisambigTable.
    ///
    /// Example: parser sees `Foo::Bar::Baz`
    ///   1. Ask ImportProcessor: what fid does `Foo::Bar` resolve to?
    ///   2. Call lookup_in(fid, "Baz")
    ///   OR pass all segments here and we walk them in the scope trie:
    fn lookup_in(self, fid: u32, segments: *vec::<string>) -> LookupResult {
        var scope = self.get_scope(fid);
        if scope == &null { return LookupResult::not_found(); }
        return scope->lookup_existing(segments);
    }

    fn all_fids(self) -> vec::<u32> {
        var result = vec::<u32>();
        result.reserve(self._by_fid.size());
        for var it = self._by_fid.begin(); it != self._by_fid.end(); ++it {
            result.push_back(static_cast::<u32>(it->first));
        }
        // Fid order: callers index per fid (MemberLookup) and "which file
        // first" must not follow the hash table.
        llvm::sort(result.begin(), result.end());
        return result;
    }

    fn types(self) -> *CanonicalTypeStore { return &self._types; }

    // --- Lang items -----------------------------------------------------------

    /// The build's lang-item table. Sema reads it through `sc->well_known`.
    fn well_known(self) -> *WellKnownDecls { return &self._well_known; }

    /// Recorded by the driver from PPResult once the graph is known.
    fn set_builtin_fid(self, fid: u32) {
        var lock = std::LockGuard(self._mu);
        self._builtin_fid = fid;
    }

    fn builtin_fid(self) -> u32 {
        var rlock = std::SharedLock(self._mu);
        return self._builtin_fid;
    }

    /// Every fid in the builtin subtree, recorded by the driver before sema
    /// runs. Sema cannot derive this itself: the test is on the module path,
    /// whose segments are PreprocessorSymbolTable ids, a name domain no Sema
    /// pass can reach.
    fn mark_builtin_fid(self, fid: u32) {
        var lock = std::LockGuard(self._mu);
        self._builtin_fids.insert(fid);
    }

    fn is_builtin_fid(self, fid: u32) -> bool {
        var rlock = std::SharedLock(self._mu);
        return self._builtin_fids.contains(fid);
    }

    fn size(self) -> usize {
        return self._by_fid.size();
    }

    fn has_fid(self, fid: u32) -> bool {
        return self._by_fid.count(static_cast::<u64>(fid)) > 0;
    }

    fn instances(self) -> *InstantiationRegistry {
        return &self._instances;
    }

    /// The record a tuple of \p arity is, minted on first use into the
    /// builtin root (TupleRecords). Null without a root or outside
    /// [2, TUPLE_MAX_ARITY]. \p root_dc: the root TU as a DeclContext --
    /// the caller (Sema) casts, since this layer cannot name TranslationUnit.
    fn tuple_pattern(self, arity: usize, root_dc: *DeclContext) -> *Decl {
        var fid = self.builtin_fid();
        if fid == 0 { return &null; }
        return self._tuples.pattern(arity, self.get_context(fid), root_dc, &self._types);
    }

    // --- Debug ---------------------------------------------------------------

    fn dump(self) {
        std::print("=== GlobalDisambigTable Dump ===");
        std::print(f"Registered files: {self._by_fid.size()}");
        std::print("");

        for fid: u32 in self.all_fids() {
            var entry = &(self._by_fid.find(static_cast::<u64>(fid))->second);
            std::print(f"[fid={fid}]");

            if entry->hoisted != &null {
                entry->hoisted->dump();
            }

            std::print("");
        }

        std::print("=== End GlobalDisambigTable ===");
    }
}