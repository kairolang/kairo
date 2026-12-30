/// --- The Kairo Project ---------------------- Driver/FrontendAction.k --- ///
///
///   Driver Layer 3: FrontendAction, the per-file pipeline executor
///   (load, preprocess, parse, sema, codegen and the post-stage dumps), with
///   the helpers only it uses (PublishOnExit, SemaSlot, ImportGroups). The
///   shared resources it borrows are CompilerInstance's (Layer 2).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "stdlib.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/Object/ObjectFile.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/TargetParser/Host.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "llvm/Support/Threading.h"
ffi "c++" import "llvm/Support/xxhash.h"
ffi "c++" import "llvm/Support/Process.h"
ffi "c++" import "llvm/ADT/StringExtras.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/MC/MCSubtargetInfo.h"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "llvm/Target/TargetMachine.h"
ffi "c++" import "llvm/Target/TargetOptions.h"
ffi "c++" import "llvm/Support/CodeGen.h"
ffi "c++" import "llvm/ADT/APFloat.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticIDs.h"
ffi "c++" import "clang/Basic/DiagnosticOptions.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Basic/TargetOptions.h"
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"
ffi "c++" import "string"
ffi "c++" import "utility"
ffi "c++" import "algorithm"
ffi "c++" import "optional"
ffi "c++" import "chrono"
ffi "c++" import "system_error"
ffi "c++" import "set"
ffi "c++" import "atomic"
ffi "c++" import "thread"
ffi "c++" import "llvm/ADT/SmallVector.h"

import API::EnvNames::no_cache
import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::CanonicalTypes::canon_mix
import AST::Context::DeclContext::DeclContext
import AST::Context::DepLog::DepLogScope
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::ImportOverlay::{
    ImportOverlay,
    OverlayTargetKind,
    OverlayVisibility,
}
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::SymbolTable
import AST::Context::TranslationUnit::{
    ImportEdge,
    TranslationUnit,
}
import AST::DeclFacts::{
    dc_of,
    decl_is_imported,
    decl_spec_kind,
    eval_stmt_decls,
    tu_of,
}
import AST::LangItems::{
    LangModules,
    LowerTargets,
    builtin_root_name,
    hex32,
}
import AST::Node::Base::{
    Decl,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    QualifiedType,
    RecordType,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations
import AST::Node::Program::TopLevelKind
import AST::Printer::PrintCore::{
    Color,
    Painter,
    PrintOptions,
}
import AST::Printer::Printers::{
    ASTPrinter,
    DeclPrinter,
    TypePrinter,
}
import AST::Serialize::RoundTrip::{
    ASTRoundTrip,
    RoundTripStats,
}
import AST::Serialize::Serializer::{
    ASTBinWriter,
    write_ast_file,
}
import AST::VisibilityFacts::{
    is_library_tu,
    pin_stem,
    pinned_key,
    stamp_tu_visibility,
}
import Codegen::Backend::CodegenAction::{
    EmitKind,
    sema_agree_checks,
    sema_agree_reports,
}
import Codegen::Backend::CodegenBackend::{
    CODEGEN_GROUP,
    CodegenJob,
    CodegenQueue,
    CodegenRun,
    INTERFACE_GROUP,
    QueueStep,
    line_levels,
}
import Codegen::Backend::EmitHeader::EmitCXXHeader
import Codegen::Backend::InterfacePCH::InterfacePCH
import Codegen::Backend::SemaAgreeReport::{
    agree_decode,
    agree_emit,
    agree_encode,
    agree_finding_copy,
    agree_left_elsewhere,
}
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
    LINE_KEYED,
}
import Codegen::Debug::NameMap::DebugNameIndex
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    PlanMode,
}
import Codegen::Sink::TextSink::TextSink
import Codegen::Sink::TokenStreamPrinter::PrintedStreams
import Codegen::Spell::Spell::Speller
import Command::FlagTranslator::FlagTranslator
import Config::Frontend::PrintUnsafe
import Config::LibraryRoots::library_roots
import Config::ResourceLayout::ResourceLayout
import Diagnostic::Code::DiagCode
import Diagnostic::FileDiagnostics::FileDiagConsumer
import Diagnostic::Registry::DiagID
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerLink
import Driver::CompilerNative
import Driver::CompilerRecovery
import Driver::InputKinds::{
    InputClass,
    classify_input,
}
import Driver::ObjectCache::ObjectCache
import Driver::Progress::{
    PROGRESS_CODEGEN,
    PROGRESS_EMIT,
    PROGRESS_IRGEN,
    PROGRESS_OPT,
    PROGRESS_PARSE,
    PROGRESS_SEMA,
    progress_begin,
    progress_end,
    progress_finish,
    progress_on,
    progress_reuse,
    progress_tick,
}
import Driver::TUResult::TUResult
import Driver::TUStage::TUStage
import Interop::Clang::ClangBackend::{
    CLANG_STARTUP_GROUP,
    ClangBackend,
}
import Interop::Clang::CodegenPCH::CodegenPCH
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Native::GlobalRecycler::GlobalRecycler
import Native::Shims::{
    header_set_late_uses,
    header_set_revivals,
    purity_can_crash,
    purity_inferred_const,
    purity_inferred_pure,
    purity_unproven_call,
    purity_unproven_loop,
}
import Native::Thread::{
    sema_mint_counter,
    sema_mint_rank,
}
import Native::TimeReport::TimeReport
import Parser::ASTParse::ASTParse
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Sema::Check::EffectPropagation::EffectTable
import Sema::Check::MemberSpecOverlap::{
    SpecOverlap,
    member_spec_overlaps,
    overlap_place,
    report_overlap,
}
import Sema::Incremental::Facts::{
    FileDeps,
    FileFacts,
    IncrFacts,
    incr_decl_id,
    incr_home_fid,
    incr_resolve_deps,
}
import Sema::Incremental::Plan::PlanModule
import Sema::Incremental::Retract::{
    RetractStats,
    retract_files,
    verify_retired,
}
import Sema::Incremental::StepCost::{
    StepCost,
    StepPhase,
}
import Sema::Resolve::ImportResolution::ImportResolution
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::TypeResolve::TypeResolution
import Sema::Sema::Sema
import Sema::SemaContext::{
    ImportReach,
    OnceMention,
    SemaContext,
    SemaPhase,
    imports_walk,
}
import Sema::SemaDump::SemaDump
import Sema::Type::LaneRules::{
    LaneArch,
    lane_arch_of,
}
import Support::Ascii::{
    copy_strings,
    has_at,
    string_less,
}
import Support::Escape::json_string
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::SourceHash::hash_source
import Support::StrongComponents::strong_components
import Support::TimeReport::{
    TimeRegion,
    time_mark_idle,
    time_region,
}
import Token::TokenKind::TokenKind
import Token::TokenPrinter::TokenPrinter
import Token::TokenText::TokenText
import Tooling::SemaObserver::SemaObserver
import std::io

/// Per-file pipeline executor.
///
/// Owned by `CompilerInstance::execute()` for the lifetime of one input file.
/// Advances through `TUStage` in order, honouring `FrontendOptions` stop-at
/// points and post-stage dump flags at each boundary.
///
/// Stages are strictly sequential on the calling thread. Load and lex must run
/// on the driver thread (shared SM/TCM writes). Preprocess through codegen are
/// per-file and will be async-dispatchable to the `ThreadPool` in a future
/// phase once SM/TCM are read-only.
///
/// `_ci` and `_resolver` are non-owning borrows valid for the lifetime of
/// `execute()`. `_pp` is owned and destroyed with the action.
pub class FrontendAction {
    pub var  path:          Path
    pub var  module_base:   ModulePath
    priv var _ci:           *CompilerInstance ///< non-owning borrow from execute()
    priv var _resolver:     *ImportResolver ///< non-owning borrow from execute()
    priv var _global_scope: *GlobalDisambigTable ///< non-owning borrow from CompilerInstance
    priv var _file_id:      u32
    priv var _fids:         [u32] ///< the graph's fids this action claimed (claim_fid)
    /// Fids whose whole import closure held no Sema-errored TU when
    /// _errored_import last walked it. Emptied where a TU becomes errored, the
    /// one write that can turn a cached answer wrong; without it every
    /// per-TU call re-walked the graph (quadratic in TUs).
    priv var _clean_closure: llvm::DenseSet<u64>
    /// Each Kairo TU's interface facts, taken at Checked under
    /// --dump-interface / --dump-deps and written at the end of _sema. Only
    /// the driver thread appends (_sema_finish runs there).
    priv var _incr:    [FileFacts]
    priv var _incr_at: llvm::DenseMap<u64, u64> ///< fid (widened) -> its place in _incr
    /// Registry entries the last retract() re-armed (refresh() checks that
    /// its Sema made each live again).
    priv var _rearmed:     [*InstanceEntry]
    priv var _rearmed_was: [string]         ///< parallel: what each was, for the reason
    /// More about the last refresh()'s refusal (which instance), for a log.
    pub var refresh_detail: string = ""
    /// The last refresh() ran Sema over all its files: a reason it then gave is
    /// about the rest of the graph
    pub var refresh_checked: bool = false
    /// The files the last check_spec_overlaps reported in: with a queue, ones
    /// an earlier slice re-checked.
    pub var overlap_files: [string]
    /// What the live check's steps cost, its own phases included.
    pub var cost: StepCost

    /// A live check that re-checks an edit's files in SLICES
    /// (LiveCheck::two_tier): retract() is called once for the whole
    /// refresh set and refresh() once per slice, with other edits'
    /// retractions and slices in between. What one refresh() of the whole
    /// set decides at its end is then decided across the calls:
    ///  - an entry a retraction re-armed must be used again by a file of
    ///    THAT retraction's set (`_rearm_set`, `_rearm_ok`), judged when
    ///    every slice is done (tier_finish);
    ///  - an adopted stand-in's record is compared with the layout it had
    ///    before the first retraction since the last tier_finish
    ///    (`_tt_old_i`), whichever slice re-reads it.
    pub var tiered: bool = false
    /// The next retract() and refresh() are of one file without the files
    /// that import it (LiveCheck::alone).
    pub var  alone:      bool                 = false
    priv var _tt_sets:   [[u32]]
    priv var _rearm_set: [u64] ///< parallel to _rearmed: its retraction's set
    priv var _rearm_ok:  [u8] ///< parallel: used again by that set, or dropped
    priv var _tt_old_i:  llvm::StringMap<u32>
    priv var _tt_old_v:  [string]
    priv var _tt_old_f:  llvm::DenseSet<u64> ///< files whose old hashes are in _tt_old_i
    /// RetractStats::first_* of every retraction since the last tier_finish.
    priv var _tt_first_prim:  [u64]
    priv var _tt_first_fid:   [u32]
    priv var _tt_first_entry: [*InstanceEntry?]
    priv var _graph:          [u32]             ///< every fid of the graph, an earlier input's too
    pub var  result:          TUResult
    priv var _stage:          TUStage
    /// Each file's place in _import_order (order_of), and by place the files
    /// of the graph it imported when the order was taken. Kept until a
    /// re-read file imports others (refresh()).
    priv var _place:    llvm::DenseMap<u64, u64>
    priv var _place_on: [[u32]]
    /// How many of ForeignRegistry::adopted, from its start, slices of this
    /// re-check compared: the file of each is done, so it stays as compared.
    priv var _adopted_ok: usize = 0
    /// FileDiagConsumer::order turned round, by name (_drain_place).
    priv var _drain_at: llvm::StringMap<u32>
    /// The import closures of the Sema run in progress, rebuilt as each run
    /// starts; every Sema of the run reads it (SemaContext::imports_reach).
    priv var _reach: ImportReach
    /// The shared engine's counts this input is judged against (see run()):
    /// what the previous input left, 0 for the first. Set by execute().
    pub var errors_at_start: u32 = 0
    pub var fatals_at_start: u32 = 0
    /// Found through an include, not named on the command line
    /// (InputKind::discovered): its object never goes to -o.
    pub var discovered: bool = false

    pub fn FrontendAction(
        self,
        const path:        Path,
        const module_base: ModulePath,
        g_scope:    *GlobalDisambigTable,
        resolver:   *ImportResolver, // one single import resolver for the full
                                     // batch; shared among all actions and threads,
                                     // fully indexed before the first action runs
        ci:         *CompilerInstance?
    ) {
        self.path        = path.copy()
        self.module_base = module_base.copy()
        self._ci           = unwrap!(ci)
        self._resolver     = resolver
        self._global_scope = g_scope
        self._stage        = TUStage::Pending
        self._file_id      = u32::MAX
        self.result.path   = path.full_path()
    }

    fn op finally (self) = default

    /// Executes the full pipeline on the calling thread.
    ///
    /// Stages are gated by `FrontendOptions`. A stage returning false halts the
    /// pipeline and leaves `_stage` at `Failed`. An early-exit stop-at flag
    /// advances `_stage` to `Done` and returns without running further stages.
    pub fn run(self) {
        var t0 = cxx::std::chrono::steady_clock::now()
        // Every way out of the action, a fatal included: a pinned line left
        // on screen would be overwritten by whatever prints next.
        finally {
            progress_finish()
        }

        finally {
            var t1 = cxx::std::chrono::steady_clock::now()
            self.result.elapsed_ms = (cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
                t1 - t0,
            ).count() as f64) / 1000.0
            self.result.stage   = self._stage
            self.result.file_id = self._file_id

            // Snapshot AFTER every stage this TU reached, whichever one halted
            // it. Every stage writes here, not only `_preprocess()`: otherwise
            // errors from parse/sema/codegen never reach `result` and a TU that
            // failed there is reported as clean.
            self.result.error_count = self._ci->diag()->error_count()
            self.result.warn_count  = self._ci->diag()->warn_count()
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"FrontendAction: begin '{self.path.full_path()}'",
        )

        // The engine is shared by every input of the batch and never reset, so
        // the gates below compare against what the PREVIOUS input left
        // (errors_at_start, set by execute(); 0 for the first). The batch total
        // would stop every input after the first one with an error, right after
        // its parse: `kairo --type-check-only a.k b.k` would not check b.k when
        // a.k failed, though clang (and a whole-tree check) reports every input's
        // errors. Not the count when run() starts: the batch's dependency scan
        // reports an input's own lexing errors (S072E) before any run(), and
        // they must still stop the first input's Sema.

        // Phase 1: load and lex write the shared SM/TCM, so the driver thread only.
        if !self._load() {
            return
        }

        // Phase 2: per-file stages async-dispatchable in a future phase.
        if !self._preprocess() {
            return
        }

        var *fe = &self._ci->invocation()->frontend
        // Past the action's own stop when a C++ input may include this file:
        // the include needs it analysed (CompilerInstance::kairo_feeds_includes).
        // And for a make rule: Sema finds which headers an ffi import reaches
        var feed = self._ci->kairo_feeds_includes()
            || fe->stops_at_preprocess() && self._ci->asks_make_rule()
        if fe->stops_at_preprocess() && !feed {
            self._stage = TUStage::Done
            return
        }

        if self._fids.is_empty() {
            self._stage = TUStage::Done
            return
        }

        if !self._parse() {
            return
        }

        // Syntax errors the parser repaired exactly (the tree is what their
        // fix-its spell), or --check-past-syntax-errors (kals): the files the
        // errors leave sound go on to Sema, and the check after it fails the
        // action as this one would have. Never for an action that stops at
        // the parse anyway.
        if self._ci->diag()->error_count() > self.errors_at_start {
            var gs = self._global_scope
            var go_on = !fe->stops_at_parse()
                && (self._ci->admit_repaired_syntax_errors(
                    gs,
                    self._fids,
                    self.errors_at_start,
                )
                    || self._ci->admit_past_syntax_errors(
                        gs,
                        self._fids,
                        self.errors_at_start,
                    ))

            if !go_on {
                self._stage = TUStage::Failed
                return
            }
        }

        if fe->stops_at_parse() && !feed {
            self._stage = TUStage::Done
            return
        }

        if !self._sema() {
            return
        }

        // Only past a clean Sema: an error Sema found between sets (R073E,
        // R001E) is the same clash, and would be reported twice.
        if self._ci->diag()->error_count() == self.errors_at_start && self._ci->headers() != &null {
            var _tv = TimeRegion("HeaderView")
            unwrap!(self._ci->header_index())->report_clashes(
                unwrap!(self._ci->headers()),
                self._graph_header_sets(),
            )
        }

        if self._ci->diag()->error_count() > self.errors_at_start {
            self._stage = TUStage::Failed
            return
        }

        self._dump_purity_stats() // --print-stats; before the stop, so --type-check-only has it
        self._dump_refold_stats()
        if fe->stops_at_sema() {
            self._stage = TUStage::Done
            return
        }

        self._dump_mem_stats() // --print-stats: after Sema, before the header release.
        // Phase A's clang instances are Sema's (HeaderIndex, M2 fills, defined!):
        // codegen reads only the merged PCH and the sets' text. With one Kairo
        // input and no C++ input including a .k, no later action needs them, so
        // they are freed before the fan-out instead of at exit: ~200 MB each,
        // the bulk of the peak.
        if self._is_last_header_reader() {
            var _tr = TimeRegion("HeaderRelease")
            unwrap!(self._ci->headers())->drain_all(self._ci->diag(), self._ci->sm())
            unwrap!(self._ci->headers())->release_all()
        }

        if !self._codegen() {
            return
        }

        self._dump_mem_stats()
        {
            var late = header_set_late_uses()->load()
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"header sets revived after release_unused: {header_set_revivals()->load()}",
            )

            if late > 0 {
                kairo::Logger::warn(
                    kairo::Logger::Stage::Driver,
                    f"{late} use(s) of a header set's clang AST after its early release",
                )

                io::eprintln(
                    f"kairo: warning: {late} use(s) of a released header set",
                )
            }
        }

        self._stage = TUStage::Done
        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"FrontendAction: done '{self.path.full_path()}' ({self.result.elapsed_ms:.2}ms)",
        )
    }

    /// No later action's Sema reads the header sets, so this one may free
    /// them: it is the one Kairo input's, no C++ input includes a `.k`, and
    /// no input follows it. An imported declaration keeps a pointer into its
    /// set's clang AST, and nothing checks that pointer before it is read.
    priv fn _is_last_header_reader(self) -> bool {
        return self._ci->kairo_only_input_count() == 1
            && !self._ci->kairo_feeds_includes()
            && self._ci->headers() != &null
    }

    pub fn stage(self) -> TUStage {
        return self._stage
    }

    pub fn file_id(self) -> u32 {
        return self._file_id
    }

    pub fn fids(self) -> [u32] {
        return self._fids.copy()
    }

    fn ok(self) -> bool {
        return self._stage == TUStage::Done
    }

    fn failed(self) -> bool {
        return self._stage == TUStage::Failed
    }

    priv static fn _ensure_parent_dir(const path: string) {
        Path::make_parent_dirs(path)
    }

    /// --print-panic-sets: every Panic<T, E...> instance the build formed
    /// (Compiler/Spec/Panic.md#canonical-sets, §1.1a), by its C++ spelling: the canonical set in
    /// order with each type id, then the layout Sema predicted (size 0:
    /// not known before C++ lays it out). Sorted, for golden tests: the
    /// registry's own order is mint order, which moves when an unrelated TU
    /// mints first.
    priv fn _dump_panic_sets(self) {
        var unsafe *ids = self._ci->panic_type_ids()
        if ids == &null {
            return
        }

        var all: [*InstanceEntry]
        self._global_scope->instances()->collect(&all)
        var rows: [string]
        for var i: usize = 0; i < all.size(); ++i {
            var *e = all[i]
            if !ids->is_panic(e->primary) || e->type_ids.size() == 0 {
                continue
            }

            var p = e->args.size() - e->type_ids.size()
            var t = ids->spelling(e->args[0])
            var r = f"Panic<{t}"
            for var k: usize = p; k < e->args.size(); ++k {
                r += ", " + ids->spelling(e->args[k])
            }

            r += f">: size {e->adt_size}, payload offset {e->payload_offset}"
            for var k: usize = 0; k < e->type_ids.size(); ++k {
                r += "\n  " + ids->spelling(e->args[p + k]) + " = 0x" + hex32(
                    e->type_ids[k],
                )
            }

            var at = rows.size()
            rows.push(r.copy())
            while at > 0 && r < rows[at - 1] {
                rows[at] = rows[at - 1].copy()
                at -= 1
            }

            rows[at] = r.copy()
        }

        io::println("-- panic sets --")
        for var i: usize = 0; i < rows.size(); ++i {
            io::println(f"{rows[i]}")
        }
    }

    // Pipeline stages: each returns true to continue, false to halt.

    /// Emits a fatal diagnostic, marks the TU as failed, and returns false.
    priv fn _fatal(self, id: DiagID, const msg: string) -> bool {
        self._ci->diag()->report(id, msg.copy()).emit()
        self.result.had_fatal = true
        self._stage           = TUStage::Failed
        return false
    }

    /// --syntax-only, unless a C++ input includes Kairo (the include needs
    /// the whole program analysed, kairo_feeds_includes).
    priv fn _syntax_only(self) -> bool {
        var *fe = &self._ci->invocation()->frontend
        return fe->is_syntax_only() && !self._ci->kairo_feeds_includes()
    }

    /// Registers the source file with `SourceManager` and obtains a file ID.
    priv fn _load(self) -> bool {
        var _t = TimeRegion("Load")

        self._stage   = TUStage::Loading
        self._file_id = self._ci->sm()->load_file(self.path)
        if self._file_id == u32::MAX {
            return self._fatal(
                DiagID::I005F,
                f"cannot open '{self.path.full_path()}'",
            )
        }

        return true
    }

    /// Runs the preprocessor walk for this file's dependency graph.
    /// The PreProcessor is batch-scoped (owned by CompilerInstance): it walks
    /// each fid exactly once across all input files, so a fid shared by two
    /// inputs is preprocessed once. Its DAG visited-set does the dedup.
    priv fn _preprocess(self) -> bool {
        var _t = TimeRegion("Preprocess")

        self._stage = TUStage::Preprocessing

        // --syntax-only is per file: it parses its inputs and nothing they
        // import, and a C++ header is not syntax, so no clang parse either. The
        // import closure is still preprocessed: an imported macro is expanded
        // in the input's own tokens, and that needs its definition.
        var syntax_only = self._syntax_only()
        if syntax_only {
            unwrap!(self._ci->pp())->drop_headers()
        }

        var pp_res = unwrap!(self._ci->pp())->preprocess(self._file_id, self.module_base)
        // The header lists this preprocess recorded are parsed as one set,
        // on the pool, overlapping the parse.
        if self._ci->headers() != &null {
            unwrap!(self._ci->headers())->start_shared()
        }

        // Only what no earlier input took: the rest is done (claim_fid). An
        // input another one imports is left with nothing, except under
        // --syntax-only, where the importer parsed only itself.
        self._graph = pp_res.fids.copy()
        self._fids.clear()
        for var f: u32 in pp_res.fids {
            var mine = self._ci->claim_fid(f)
            if mine || syntax_only && f == self._file_id {
                self._fids.push(f)
            }
        }

        // Which fid is the builtin module, recorded once for the build. Sema fills
        // the lang-item table from it (NameResolution); it cannot identify the fid
        // itself, because ModulePath segments are PP SymbolIDs and Sema has no
        // symbol table. u32::MAX means no builtin root: the lang items stay
        // unbound and whichever pass needs one diagnoses it at the use.
        if pp_res.builtin_fid != u32::MAX {
            self._global_scope->set_builtin_fid(pp_res.builtin_fid)
            self._mark_builtin_tree(pp_res.builtin_fid)
        }

        // error_count/warn_count are snapshotted once in run()'s finally block,
        // after every stage this TU reaches, not here.

        if self._ci->diag()->fatal_count() > self.fatals_at_start {
            self.result.had_fatal = true
            self._stage           = TUStage::Failed
            return false
        }

        if !pp_res.ok {
            self._stage = TUStage::Failed
            return false
        }

        // NOTE: no clang preload here. Kairo fids are mirrored into the clang SM
        // by ClangLocMap::rebind(), inside the codegen action window, the only
        // place a FileID survives FrontendAction::BeginSourceFile's
        // clearIDTables(). Registering off-thread after preprocess produced a map
        // that was stale from the first ExecuteAction onward.

        var *fe = &self._ci->invocation()->frontend
        if fe->dump_preprocessed {
            self._dump_preprocessed_source()
        }

        if fe->print_tokens {
            self._dump_tokens()
        }

        if fe->print_macros {
            self._dump_macros()
        }

        if fe->print_imports {
            self._dump_imports()
        }

        return true
    }

    /// Marks every file under the builtin root, the root included, before
    /// anything is parsed: the parser exempts library files from the user's
    /// --cmax-scope-depth (VisibilityFacts::is_library_tu), and Sema reads the
    /// same marks. Not gated on --no-builtins: a builtin root its flag names
    /// is still compiled when a file imports it, and an unmarked builtin file
    /// resolves `[T;]` against an empty lang-item table.
    priv fn _mark_builtin_tree(self, bfid: u32) {
        self._global_scope->mark_builtin_fid(bfid)
        var bsym = unwrap!(self._ci->pp())->get_symbol_table()->intern(
            builtin_root_name(),
        )

        for var i: usize = 0; i < self._fids.size(); ++i {
            var fid = self._fids[i]
            if fid == bfid || self._ci->is_foreign_fid(fid) {
                continue
            }

            var *pctx? = self._global_scope->get_context(fid)
            if pctx == &null {
                continue
            }

            var *psegs = &pctx->module_base.segments
            if psegs->size() > 0 && (*psegs)[0].name == bsym {
                self._global_scope->mark_builtin_fid(fid)
            }
        }
    }

    priv fn _parse(self) -> bool {
        var _t = TimeRegion("Parse")

        self._stage = TUStage::Parsing

        // tree order, fids[0] == main. A C++ header is never in _fids (the PP
        // never walks one), but a fid is only a number: filter anyway, because a
        // header TU reaching ASTParse would lex C++ as Kairo and overwrite the TU
        // Sema/Foreign filled.
        var fids: [u32]
        for var f: u32 in self._fids {
            if self._ci->is_foreign_fid(f) {
                continue
            }

            fids.push(f)
        }

        // --syntax-only: the closure is indexed (the parser's disambiguation
        // reads imported names), but only the input is parsed in full, so only
        // its errors are reported.
        var parse_fids  = llvm::SmallVector<u32, 64>()
        var syntax_only = self._syntax_only()
        for var f: u32 in fids {
            if syntax_only && f != self._file_id {
                continue
            }

            parse_fids.push_back(f)
        }

        // index phase: Index-mode ASTParse over each fid (same grammar as the
        // full parse, shallow materialization), not a token-level
        // pre-pass.

        {
            var _ti = TimeRegion("Index")

            for var fid: u32 in fids {
                var unsafe *captured_rec = TimeReport::current()
                self._ci->pool()->enqueue(
                    kairo::SmallFunction<64>(
                        fn () |fid, self, captured_rec| {
                            var _kt   = TimeReport::Worker(captured_rec)
                            var *gs   = self._global_scope
                            var *ctx? = gs->begin_index(fid)
                            if ctx != &null {
                                var indexer = ASTParse(
                                    ctx,
                                    &null,
                                    gs,
                                    ASTParse::ParseMode::Index,
                                )

                                indexer.index()
                                gs->finish_index(fid)
                            }
                        },
                    ),
                    5,
                )
            }

            self._ci->pool()->wait_group(5)
        }

        // parallel parse + low-water-mark flush
        {
            var _tp = TimeRegion("Full")
            var N   = parse_fids.size()
            progress_begin(PROGRESS_PARSE, N)
            var unsafe *time_rec = TimeReport::current()
            var        *time_sm  = self._ci->sm()
            var unsafe *time_flush = TimeReport::region_under(
                time_rec,
                "DiagFlush",
            )

            TimeReport::mark_idle(time_flush)

            // done[i] published (release) by the parse task for fids[i];
            // read (acquire) by the flusher. Outlives both: the flusher is
            // joined and the parse group drained before this scope ends.
            var done = cxx::std::vector<kairo::std::Atomic<bool>>(N)
            var unsafe *done_data = done.data()

            var        *engine    = self._ci->diag()
            var unsafe *fids_data = parse_fids.data()
            var        *gs        = self._global_scope

            // flusher: drains contiguous done-prefix in fid order, single-threaded.
            var flusher = cxx::std::#thread(
                fn () |time_rec, time_flush, N, done_data, fids_data, gs, engine| {
                    var _kr           = TimeReport::ThreadRoot(time_rec)
                    var _kf           = TimeReport::Scope(time_flush)
                    var cursor: usize = 0
                    while cursor < N {
                        if done_data[cursor].load(
                            cxx::std::memory_order_acquire,
                        ) {
                            var fid:  u32 = fids_data[cursor]
                            var *ctx?     = gs->get_context(fid)
                            if ctx != &null {
                                ctx->diag_sink.drain_into(engine, ctx->sm)
                            }

                            ++cursor
                        } else {
                            // Parks until PublishOnExit's notify.
                            done_data[cursor].wait(
                                false,
                                cxx::std::memory_order_acquire,
                            )
                        }
                    }
                },
            )

            for var i: usize = 0; i < N; ++i {
                var fid: u32 = parse_fids[i]
                self._ci->pool()->enqueue(
                    kairo::SmallFunction<64>(
                        fn () |gs, fid, done_data, i, time_rec, time_sm| {
                            var _kt     = TimeReport::Worker(time_rec)
                            var publish = PublishOnExit(&done_data[i])

                            var *ctx? = gs->get_context(fid)
                            if ctx != &null {
                                var parser = ASTParse(
                                    ctx,
                                    &null,
                                    gs,
                                    ASTParse::ParseMode::Full,
                                )

                                var *tu = parser.parse()
                                ctx->tu = tu
                                if !is_null_addr(time_sm) {
                                    _kt.units(
                                        time_sm->get_file_size(fid) as u64,
                                        "B".c_str(),
                                    )
                                }
                            }

                            if !is_null_addr(time_sm) && progress_on() {
                                progress_tick(
                                    PROGRESS_PARSE,
                                    time_sm->get_filename(fid),
                                )
                            }
                        },
                    ),
                    6,
                )
            }

            self._ci->pool()->wait_group(6) // all parses done => all done[i] set
            flusher.join()                  // flusher drains tail, exits
            progress_end(PROGRESS_PARSE)
        }

        // Before any dump: under --ast-roundtrip the tree the dumps and Sema
        // see is the reloaded one.
        if !self._ast_serialize(
            Slice<const u32>(parse_fids.data(), parse_fids.size()),
        ) {
            return false
        }


        for var f: u32 in fids {
            var *rc? = self._global_scope->get_context(f)
            var *rt? = if (rc != &null) => (rc->tu) else => &null
            if rt != &null {
                rt->root_input = f == self._file_id || self._ci->is_root_input(f)
                // before Sema folds `eval if`: a branch it drops is listed too
                if self._ci->invocation()->frontend.print_unsafe != PrintUnsafe::Off {
                    self._ci->unsafe_uses.collect(unwrap!(rt))
                }
            }
        }

        var ast_mode = self._ci->invocation()->frontend.print_ast.copy()
        if !ast_mode.is_empty() {
            var use_color              = !self._ci->invocation()->diag.no_color
            var opts:     PrintOptions
            if ast_mode == "tree" {
                opts = PrintOptions::dump()
            } else if ast_mode == "flat" {
                opts = PrintOptions::diag()
            } else if ast_mode == "canonical" {
                opts = PrintOptions::canonical()
            } else {
                return self._fatal(
                    DiagID::I010F,
                    f"invalid --print-ast value '{ast_mode}'; expected one of: tree, flat, canonical",
                )
            }

            opts.color = use_color
            for var fid: u32 in parse_fids {
                io::println(
                    f"============== AST ({ast_mode}) for fid {fid} ==============",
                )

                var *ctx? = self._global_scope->get_context(fid)
                if ctx == &null {
                    return self._fatal(
                        DiagID::I006F,
                        f"failed to get context for fid {fid}",
                    )
                }

                var *tu? = ctx->tu
                if tu == &null {
                    return self._fatal(
                        DiagID::I006F,
                        f"parse failed for fid {fid}",
                    )
                }

                ASTPrinter::print(tu, opts)
            }
        }

        /// # print-symbols: frozen per-DeclContext symbol tables
        /// Styled by the same --print-ast value (default 'tree' -> dump()); when
        /// --print-ast is unset we still honor --print-symbols with diag() (flat)
        /// rows, since the symbol dump renders decls one-line regardless.
        if self._ci->invocation()->frontend.print_symbols {
            var use_color              = !self._ci->invocation()->diag.no_color
            var sym_opts: PrintOptions = PrintOptions::diag()
            if ast_mode == "tree" {
                sym_opts = PrintOptions::dump()
            } else if ast_mode == "canonical" {
                sym_opts = PrintOptions::canonical()
            }

            sym_opts.color = use_color

            for var fid: u32 in parse_fids {
                var *ctx? = self._global_scope->get_context(fid)
                if ctx == &null {
                    continue
                }

                var *tu? = ctx->tu
                if tu == &null {
                    continue
                }

                io::println(
                    f"============== SYMBOLS for fid {fid} ==============",
                )

                self._dump_symbols(tu, ctx, sym_opts)
            }
        }

        // dump the hoisted scope as well
        if !ast_mode.is_empty() {
            io::println(f"-- hoisted scope: {self.path.full_path()} --")
            self._global_scope->dump()
        }

        self._dump_mem_stats()
        return true
    }

    /// The serialized-AST test flags (Compiler/Spec/Serialization.md), run
    /// once every file is parsed and before anything reads a tree:
    /// --emit-ast-bin writes the entry file's AST, --verify-ast-roundtrip
    /// reloads each file's AST beside the parsed one and compares them, and
    /// --ast-roundtrip (or KAIRO_AST_ROUNDTRIP=1) replaces each parsed tree
    /// with its reloaded one, so the rest of the pipeline runs on what the
    /// reader built.
    ///
    /// On this thread, one file at a time: a reader appends to its file's
    /// immediate table and, for a macro another file defines, to that
    /// file's, and nothing else is running to race it here.
    priv fn _ast_serialize(self, fids: [const u32;]) -> bool {
        var *fe = &self._ci->invocation()->frontend
        if fe->emit_ast_bin.is_empty() && (!fe->ast_roundtrip) && (!fe->verify_ast_roundtrip) {
            return true
        }

        // Created only here, so a run without these flags reports the same
        // --time-passes rows it always did.
        var _t = TimeRegion("ASTSerialize")

        var psym: *PreprocessorSymbolTable? = null
        if self._ci->pp() != &null {
            psym = unwrap!(self._ci->pp())->get_symbol_table()
        }

        var *gs   = self._global_scope
        var stats = RoundTripStats{}

        for var fid: u32 in fids {
            var *ctx? = gs->get_context(fid)
            if ctx == &null || ctx->tu == &null {
                continue
            }

            var name = self._ci->sm()->get_filename(fid)

            if (!fe->emit_ast_bin.is_empty()) && fid == self._file_id {
                var w = ASTBinWriter()
                if !w.write(ctx->tu, psym, gs) {
                    var why = w.error()
                    return self._fatal(
                        DiagID::I002F,
                        f"cannot serialize the AST of {name}: {why}",
                    )
                }

                if !write_ast_file(fe->emit_ast_bin, w.out) {
                    return self._fatal(
                        DiagID::U023F,
                        f"cannot write {fe->emit_ast_bin}",
                    )
                }
            }

            var err: string
            if fe->verify_ast_roundtrip {
                if !ASTRoundTrip::verify(ctx->tu, psym, gs, &stats, &err) {
                    return self._fatal(
                        DiagID::I002F,
                        f"AST round trip of {name} failed: {err}",
                    )
                }
            }

            if fe->ast_roundtrip {
                if !ASTRoundTrip::replace(ctx, psym, gs, &stats, &err) {
                    return self._fatal(
                        DiagID::I002F,
                        f"AST round trip of {name} failed: {err}",
                    )
                }
            }
        }

        if fe->print_stats && stats.files > 0 {
            io::println(
                f"[stats] ast-serialize: {stats.files} files, {stats.bytes} bytes for {stats.source} source bytes, {stats.nodes} nodes, {stats.tokens} tokens, {stats.payloads} payloads, {stats.strings} strings",
            )
        }

        return true
    }

    priv fn _sema(self) -> bool {
        // Timed per piece, not as one region: this function also runs the FFI
        // header join, the lowerings and mono, none of which is semantic
        // analysis, and a "Sema" row that contained them misreported all three.
        self._stage = TUStage::Sema
        var *fe = &self._ci->invocation()->frontend
        // --dump-type-info has no consumer: SemaDump's expression-types section is
        // private to its whole-TU walk, so there is no cheap per-expression hook
        // here. It is marked unimplemented centrally rather than faking a header.

        // --print-sema styling follows --print-ast, exactly like --print-symbols:
        // 'tree' -> dump(), 'canonical' -> canonical(), otherwise flat diag rows.
        var sema_opts: PrintOptions = PrintOptions::diag()
        if fe->print_sema || fe->print_lowered {
            var ast_mode = fe->print_ast.copy()
            if ast_mode == "tree" {
                sema_opts = PrintOptions::dump()
            } else if ast_mode == "canonical" {
                sema_opts = PrintOptions::canonical()
            }

            sema_opts.color = !self._ci->invocation()->diag.no_color
        }

        if fe->print_sema {
            io::println(f"-- sema: {self.path.full_path()} --")
        }

        // Phase A of header import joins here. Every set requested during
        // preprocess must be PARSED before it can be indexed, and INDEXED before
        // phase I of any importer folds its headers. Indexing mints the header
        // fids, so it runs on this (driver) thread; _attach_ffi_edges then stamps
        // each ffi ImportDecl with the closure it imports.
        // The runtime's C objects need nothing from Kairo: compile them on the
        // pool now, while the serial Sema below leaves it idle.
        self._ci->prestart_runtime()

        var *hc? = self._ci->headers()
        if hc != &null {
            var _th = TimeRegion("Headers")
            {
                var _tw = TimeRegion("HeaderSetWait")
                hc->wait_all()
            }

            for var fid: u32 in self._fids {
                var *hctx? = self._global_scope->get_context(fid)
                if hctx == &null {
                    continue
                }

                var *htu? = hctx->tu
                if htu == &null || htu->header_set == &null {
                    continue
                }

                var unsafe *view = unsafe (htu->header_set as unsafe *HeaderSet)
                // A view's headers were parsed in the build's one shared
                // set; from here on the TU's set IS that set, and only the ffi
                // closures below still read which file the view's spelling meant.
                var unsafe *hs = view
                if view->shared != &null {
                    hs = view->shared
                }

                unwrap!(self._ci->header_index())->index(hs)
                // The set's build-time clang diagnostics, buffered on the pool
                // thread (HeaderSet::diag_buf): into the engine now the build
                // has joined. A set shared by several TUs drains once.
                hs->drain_diags(self._ci->diag(), self._ci->sm())
                self._attach_ffi_edges(htu, hctx, hs, view)
                htu->header_set = unsafe (hs as unsafe *void)
            }

            // Phase B's merged PCH needs nothing but the sets that just joined:
            // build it on the pool now, overlapping Sema and the lowerings,
            // rather than on the driver thread when codegen starts (about 45 ms
            // there on a hello-sized program). _codegen joins it. A run that
            // stops earlier still needs it with two sets or more: it is the
            // view a clash between sets shows in (HeaderSetCache::report_view).
            var gsets = self._graph_header_sets()
            if gsets.size() > 1 || (gsets.size() > 0 && !fe->stops_before_codegen()) {
                hc->prebuild_codegen_pch(gsets, "", TimeReport::current())
            }

            // And one per level a line object or keyed companion compiles at
            // (_graph_line_words): the reader refuses a PCH of other features.
            if gsets.size() > 0 && !fe->stops_before_codegen() {
                for var w in self._graph_line_words() {
                    hc->prebuild_codegen_pch(gsets, w, TimeReport::current())
                }
            }
        }

        // Each module's top C++ namespace, decided once for the build
        // (Speller::decide_tops) from the graph's header sets, now that they
        // are joined and before any stand-in (TypeExport) or TU is spelled. Not
        // only under `hc`: a build with no C++ headers still renames `main`.
        {
            var tsets          = self._graph_header_sets()
            var tops: [string]
            for var tf: u32 in self._graph {
                var *tctx? = self._global_scope->get_context(tf)
                if tctx == &null || tctx->tu == &null {
                    continue
                }

                var tcg = CodegenContext(
                    tctx,
                    &null,
                    unwrap!(self._ci->pp())->get_symbol_table(),
                    self._global_scope->instances(),
                )

                var tsp = Speller(&tcg)
                tops.push(tsp.top_segment(tctx->tu))
            }

            // the closure takes `tsets`
            var sets = tsets.copy()
            Speller::decide_tops(
                &tops,
                fn (c: string) -> bool {
                    for var k: usize = 0; k < tsets.size(); ++k {
                        if tsets[k]->declares_global(c) {
                            return true
                        }
                    }

                    return false
                },
            )

            // Which files a header may add a rival function to
            // (TranslationUnit::cxx_rivals), asked here for the same reason.
            // Without -finfer-purity only the library is marked
            // (Speller::may_mark), and no class of a header is walked for it.
            var asks   = self._ci->invocation()->lang.infer_purity == 1
            var rivals = false
            for var k: usize = 0; asks && k < sets.size() && !rivals; ++k {
                rivals = sets[k]->overloads_class_operator()
            }

            for var tf: u32 in self._graph {
                var *tctx? = self._global_scope->get_context(tf)
                if tctx == &null || tctx->tu == &null {
                    continue
                }

                var *ttu = unwrap!(tctx->tu)
                ttu->cxx_rivals = rivals
                if !asks || rivals {
                    continue
                }

                var tcg = CodegenContext(
                    tctx,
                    &null,
                    unwrap!(self._ci->pp())->get_symbol_table(),
                    self._global_scope->instances(),
                )

                var tsp = Speller(&tcg)
                var ns  = tsp.file_namespace(ttu)
                for var k: usize = 0; k < sets.size() && !ttu->cxx_rivals; ++k {
                    ttu->cxx_rivals = sets[k]->opens_namespace(ns)
                }
            }
        }

        // Clang builtins, the fourth source of unqualified names. Here because
        // init mints a foreign TU (HeaderIndex writes the SM and the global
        // table: driver thread only) and must finish before the first
        // SemaContext. Outside the header block on purpose: a TU that imports
        // no C++ can still call `__builtin_expect`.
        //
        // startup() is idempotent and joins the pool task through the backend's
        // mutex; it is normally long done by now. Timed apart from init so a
        // stall reads as what it is.
        {
            var *be? = self._ci->backend()
            var *bi? = self._ci->builtins()
            if be != &null && bi != &null {
                {
                    var _tj = TimeRegion("BuiltinStartupJoin")
                    be->startup()
                }

                // A startup that failed (a word --mllvm rejects, a target
                // clang cannot make, as --march=bogus) leaves no clang at
                // all: no builtin, no header, so every builtin file's use of
                // `__builtin_*` was an R020E flood under the real error.
                // A missing sysroot or resource dir does NOT fail
                // the startup (it is a P008W / header errors, and the
                // backend runs), so those keep type-checking.
                if !be->ready() {
                    return self._fatal(
                        DiagID::I006F,
                        "the clang backend failed to start (the error above says why); nothing can be type-checked without it",
                    )
                }

                bi->init(
                    be->oracle(),
                    self._ci->sm(),
                    unwrap!(self._ci->header_index()),
                    self._global_scope,
                    unwrap!(self._ci->foreign_registry()),
                )

                var x86 = bi->macro_predefined("__x86_64__") || bi->macro_predefined("__i386__")
                self._ci->invocation()->target.no_sse2 = x86 && !bi->macro_predefined("__SSE2__")
            }
        }

        // The PRELUDE, as a real ImportDecl. The PP folded the builtin root into
        // the import GRAPH, so it is parsed, ordered and admitted, but a graph
        // edge binds no NAMES: phase I builds a TU's overlay from tu->imports and
        // nothing else, so without this every user TU sees an empty builtin
        // surface and `string` fails to resolve.
        //
        // Injected HERE because this is the one point where both halves exist:
        // ctx->tu is set by the parse above, and phase I runs just below.
        //
        // resolved_fid is stamped rather than resolved. FileImportIndex resolves a
        // path by SPELLING path_segments, and a synthesized node has none to
        // spell; a wildcard fold reads resolved_fid and never looks at the path.
        //
        // The builtin files were marked after the preprocess
        // (_mark_builtin_tree); only injection is decided here.
        var bfid = self._global_scope->builtin_fid()
        if bfid != u32::MAX {
            var bsym = unwrap!(self._ci->pp())->get_symbol_table()->intern(
                builtin_root_name(),
            )

            var inject = !self._ci->invocation()->pp.no_builtins
            // Which library this is, off the root's own table: the parser
            // froze it, and no TU's Sema has started.
            self._global_scope->well_known()->set_two_word(
                self._global_scope->lookup_in(
                    bfid,
                    LangModules::library_edition(),
                ).found(),
            )

            var afid = self._alloc_module_fid()
            {
                for var i: usize = 0; i < self._fids.size(); ++i {
                    var fid = self._fids[i]
                    if fid == bfid { // the builtin root is its own prelude
                        continue
                    }

                    var *pctx? = self._global_scope->get_context(fid)
                    if pctx == &null {
                        continue
                    }

                    var *ptu? = pctx->tu
                    if ptu == &null {
                        continue
                    }

                    if ptu->is_foreign { // clang-owned; it has no Kairo overlay.
                        continue
                    }

                    // Every file UNDER the builtin root is part of the prelude
                    // rather than a consumer of it. Injecting there would make
                    // builtin reach itself by a second path, and the re-export
                    // fold would then depend on its own overlay being complete.
                    var *psegs = &pctx->module_base.segments
                    if psegs->size() > 0 {
                        var phead = (*psegs)[0]
                        if phead.name == bsym {
                            // A `T?` is the root's `Null`, which must be
                            // bound before this file is lowered: the edge puts
                            // it in the root's import group and binds no name.
                            if ptu->has_nullable_type {
                                self._push_prelude_import(
                                    pctx,
                                    ptu,
                                    fid,
                                    bfid,
                                    false,
                                )
                            }

                            continue
                        }
                    }

                    if !inject {
                        continue
                    }

                    self._add_prelude_imports(pctx, fid, bfid, afid)
                }
            }
        }

        // --prelude <file> / --force-include <file>: the PP folded each file into
        // the import GRAPH, which orders and parses it but binds no names (see the
        // builtin note above), so without a real wildcard ImportDecl the entry TU
        // reports every one of their declarations as undeclared (R020E).
        //
        // The ENTRY TU only, not every fid: a force-included file may itself import
        // helper modules, and injecting its wildcard into those would close a cycle
        // in the overlay fold. Flags apply per input file, so each input's own
        // action gets its own injection. load_file is a cache hit here (the PP
        // loaded the same paths), so this re-derives the fids without PP state.
        {
            var xfids = llvm::SmallVector<u32, 2>()
            if !self._ci->invocation()->pp.no_builtins
                && self._ci->invocation()->pp.prelude_path.size() > 0 {
                xfids.push_back(
                    self._ci->sm()->load_file(
                        Path(self._ci->invocation()->pp.prelude_path),
                    ),
                )
            }

            for *xpath in self._ci->invocation()->pp.force_includes {
                xfids.push_back(self._ci->sm()->load_file(Path(*xpath)))
            }

            var *xctx? = self._global_scope->get_context(self._file_id)
            if xfids.size() > 0 && xctx != &null {
                var *xtu? = xctx->tu
                if xtu != &null && !xtu->is_foreign {
                    for var xi: usize = 0; xi < xfids.size(); ++xi {
                        var xf = xfids[xi]
                        // u32(-1): load_file already reported the missing path.
                        // A self-include is a no-op, not a self-edge.
                        if xf == u32::MAX || xf == 0 || xf == self._file_id {
                            continue
                        }

                        self._push_prelude_import(
                            unwrap!(xctx),
                            unwrap!(xtu),
                            self._file_id,
                            xf,
                            true,
                        )
                    }
                }
            }
        }

        // Phases I -> E -> V -> N -> T -> checks (ImportResolution, Expand,
        // Verify, NameResolution, TypeResolution/ChainBinding, then the
        // signature/layout checks) across every fid of this TU's graph. Run in
        // REVERSE tree order so leaf modules build their overlays before
        // importers fold re-exports (DAG order guarantees source-overlay
        // completeness, Compiler/Spec/Pipeline.md #2). Each TU runs to Typed, then (past
        // the panic-set barrier) through the late checks, the lowerings and
        // M1 / M2 (_sema_group).
        var n     = self._fids.size()
        var order = self._import_order()

        // The panic-set barrier (Compiler/Spec/Panic.md#declared-sets, Compiler/Spec/Pipeline.md "The Typed
        // barrier"). A set is the union of its callees' sets, and a callee is
        // only ever in the caller's import closure, so a TU's sets are final
        // once every TU it reaches through imports is typed. In import order
        // that holds for free, except inside an import CYCLE (a.k and b.k
        // importing each other type-check today), which has no order in which
        // every callee is finished first. So the graph runs in groups, one per
        // strongly connected component of the import graph: every TU of a group
        // goes to SemaPhase::Typed, the group's sets are solved at once, and
        // then each goes on. A group is one TU everywhere there is no cycle.
        // Every TU's module and default visibility, here, before any Sema
        // runs: parallel Sema reads another TU's from any worker
        // (AST/VisibilityFacts.k), so they are written while one thread runs.
        for var vfid: u32 in self._fids {
            var *vctx? = self._global_scope->get_context(vfid)
            if vctx != &null && vctx->tu != &null {
                stamp_tu_visibility(vctx->tu)
            }
        }

        var groups = ImportGroups()
        groups.build(order, self._global_scope)
        self._reach.build(groups.fids, groups.starts, self._global_scope)
        // A header set nothing imported points into (HeaderSet::contributed is
        // false: 85 of the self-host graph's 115) is still each owning TU's
        // fallback for a fill or a deduction its first set cannot spell, and only during that TU's Sema. So it is freed once the last
        // TU owning it has run its group, instead of at exit (~200 MB each).
        // One action only: a later input's graph may own it too.
        var early_release = self._is_last_header_reader() && !fe->live_check
        var set_owners    = llvm::DenseMap<u64, u64>()
        if early_release {
            for var fid: u32 in self._fids {
                var *octx? = self._global_scope->get_context(fid)
                if octx == &null {
                    continue
                }

                var *otu? = octx->tu
                if otu == &null || otu->header_set == &null {
                    continue
                }

                set_owners[otu->header_set as usize as u64] += 1
            }
        }

        var effects: EffectTable
        var ngroups              = ((groups.starts.size() - 1) as u64)
        var rank_base = self._global_scope->instances()->reserve_ranks(ngroups)
        var workers   = self._sema_workers()
        progress_begin(PROGRESS_SEMA, groups.fids.size())
        if workers > 1 {
            self._sema_parallel(
                &groups,
                &effects,
                rank_base,
                fe->print_sema,
                fe->print_lowered,
                sema_opts,
                early_release,
                &set_owners,
            )
        } else {
            for var g: usize = 0; g + 1 < groups.starts.size(); ++g {
                var members: [u32]
                for var k: usize = (groups.starts[g]); k < (groups.starts[g + 1]); ++k {
                    members.push(groups.fids[k])
                }

                // The same mint ranks as the parallel driver, so the registry
                // keys its worklist the same way under either.
                var slot = SemaSlot()
                slot.rank = group_rank(rank_base, g as u64)
                slot.enter()
                self._sema_group(
                    &members,
                    &effects,
                    fe->print_sema,
                    fe->print_lowered,
                    sema_opts,
                )

                SemaSlot::leave()
                if members.size() > 0 && progress_on() {
                    progress_tick(
                        PROGRESS_SEMA,
                        self._ci->sm()->get_filename(members[0]),
                        members.size(),
                    )
                }

                if early_release {
                    self._release_group_sets(members, &set_owners)
                }
            }
        }

        progress_end(PROGRESS_SEMA)
        // Past every group: a mint from here on (codegen, the next input's
        // header indexing) goes after all of this action's Sema in the
        // worklist.
        self._global_scope->instances()->set_floor_rank(
            group_rank(rank_base, ngroups),
        )

        self.check_spec_overlaps()
        if fe->print_imports {
            self._dump_overlays()
        }

        if !fe->dump_import_uses.is_empty() {
            self._dump_import_uses(fe->dump_import_uses)
        }

        if (!fe->dump_interface.is_empty()) || (!fe->dump_deps.is_empty()) || self._ci->incr.on {
            self._dump_incremental(fe->dump_interface, fe->dump_deps)
        }

        // Incremental Sema's input list: every file of every header set, so
        // a header edit is a miss though no Kairo file changed. From the
        // sets, not the SourceManager: a header clang read but no Kairo
        // declaration names has no fid there (kfid 0).
        if self._ci->incr.on || fe->live_check {
            for var hs: unsafe *HeaderSet in self._graph_header_sets() {
                for var i: usize = 0; i < hs->files.size(); ++i {
                    self._ci->header_inputs.push(hs->files[i].path.copy())
                }
            }
        }

        if fe->print_panic_sets {
            self._dump_panic_sets()
        }

        // The EmitPlan is codegen's, but it reads only sema's resolved links, so
        // it can be built and dumped here without a backend. That is what makes
        // it testable at all today: EmitIR cannot yet emit a record, so a full
        // codegen run over a file with a class never reaches the plan.
        if fe->print_emit_plan {
            for var i: usize = 0; i < n; ++i {
                var fid   = self._fids[n - 1 - i]
                var *ctx? = self._global_scope->get_context(fid)
                if ctx == &null {
                    continue
                }

                var *tu? = ctx->tu
                if tu == &null {
                    continue
                }

                var *psym = unwrap!(self._ci->pp())->get_symbol_table()
                var cg = CodegenContext(
                    ctx,
                    &null,
                    psym,
                    self._global_scope->instances(),
                )

                var plan = EmitPlan(&cg, PlanMode::Preamble)
                plan.run()
                plan.dump(self._ci->sm()->get_filename(fid))

                // The header root set too (own pub decls, no uses), so both
                // are golden-testable from one flag. A pathless TU has no
                // header (EmitCXXHeader skips it), so its dump would be noise.
                if Speller::is_entry_tu(tu) {
                    continue
                }

                var hcg = CodegenContext(
                    ctx,
                    &null,
                    psym,
                    self._global_scope->instances(),
                )

                var hplan = EmitPlan(&hcg, PlanMode::Header)
                hplan.run()
                hplan.dump(self._ci->sm()->get_filename(fid))
            }
        }

        // The interface text needs no clang either, so it is produced here and
        // works under --type-check-only. A header now carries the module's
        // inline and template bodies (EmitCXXHeader), so --emit-headers runs
        // EmitIR over them and ICEs on any such body EmitIR cannot emit yet, as a
        // full codegen run would.
        // A sibling loop, not the plan loop: that one skips a pathless TU before
        // its header dump, and a pathless TU still has a preamble.
        //
        // First, which hidden decls another file's header names (EmitPlan::note_borrowed): their home headers declare them, so every
        // header plan has to see the whole set. Serial, before any header.
        // Over every graph of the compile so far (CompilerInstance::
        // header_graph), whose headers are all written again below: a file
        // an earlier input claimed may be the home of a decl only this
        // input's headers name, or sit in a cycle only this input closes.
        var *hg = &self._ci->header_graph
        if !fe->emit_headers.is_empty() {
            for var f: u32 in self._graph {
                var have = false
                for var k: usize = 0; k < hg->size(); ++k {
                    if (*hg)[k] == f {
                        have = true
                        break
                    }
                }

                if !have {
                    hg->push(f)
                }
            }
        }

        var hn = hg->size()
        if !fe->emit_headers.is_empty() && !self._ci->diag()->has_errors() {
            EmitPlan::clear_borrowed()
            var grew   = true
            var rounds = 0
            while grew && rounds < 8 {
                grew   = false
                rounds = rounds + 1
                for var i: usize = 0; i < hn; ++i {
                    var *bctx? = self._global_scope->get_context((*hg)[i])

                    if bctx == &null || bctx->tu == &null || Speller::is_entry_tu(bctx->tu) {
                        continue
                    }

                    var bcg = CodegenContext(
                        bctx,
                        &null,
                        unwrap!(self._ci->pp())->get_symbol_table(),
                        self._global_scope->instances(),
                    )

                    var bplan = EmitPlan(&bcg, PlanMode::Header)
                    bplan.run()
                    if bplan.note_borrowed() {
                        grew = true
                    }
                }
            }

            // Then which headers include each other in a cycle (modules may
            // import each other; the builtin library's do): such a header is
            // written as two files (EmitCXXHeader), and every header of the
            // cycle has to know the others.
            var hpaths: [string]
            var hfrom:  [usize]
            var hto:    [string]
            for var i: usize = 0; i < hn; ++i {
                var *bctx? = self._global_scope->get_context((*hg)[i])
                if bctx == &null || bctx->tu == &null || Speller::is_entry_tu(bctx->tu) {
                    continue
                }

                var bcg = CodegenContext(
                    bctx,
                    &null,
                    unwrap!(self._ci->pp())->get_symbol_table(),
                    self._global_scope->instances(),
                )

                var bplan = EmitPlan(&bcg, PlanMode::Header)
                bplan.run()
                var incs = bplan.header_includes(0 as u8)
                for var k: usize = 0; k < incs.size(); ++k {
                    hfrom.push(hpaths.size())
                    hto.push(incs[k].copy())
                }

                hpaths.push(bplan.own_header_path())
            }

            EmitPlan::note_header_cycles(hpaths, hfrom, hto)
        }

        if fe->print_cxx {
            for var i: usize = 0; i < n; ++i {
                var fid   = self._fids[n - 1 - i]
                var *ctx? = self._global_scope->get_context(fid)
                if ctx == &null {
                    continue
                }

                var *tu? = ctx->tu
                if tu == &null {
                    continue
                }

                // codegen's gate, per TU: an errored TU or an importer of one
                // has decls no lowering reached and the emitters ICE on them.
                // Its errors still print and fail the run; the TUs it does not
                // reach (the builtin library's) still dump.
                var one: [u32]
                one.push(fid)
                if self._errored_import(one) != u32::MAX {
                    continue
                }

                // An empty TU prints nothing, not even its banner: a module that
                // only re-exports must not change a golden.
                if !self._tu_is_empty(fid) {
                    var ts = TextSink(self._ci->sm(), self._ci->tcm())
                    var tcg = CodegenContext(
                        ctx,
                        &ts,
                        unwrap!(self._ci->pp())->get_symbol_table(),
                        self._global_scope->instances(),
                    )

                    var tplan = EmitPlan(&tcg, PlanMode::Preamble)
                    tplan.run()
                    tcg.advance_phase(CodegenPhase::Planned)
                    InterfaceEmitter(&tcg, &tplan).run()
                    io::println(
                        f"============== CXX PREAMBLE fid {fid}: {self._ci->sm()->get_filename(fid)} ==============",
                    )

                    io::println(f"{ts.out}")
                }
            }
        }

        if !fe->emit_headers.is_empty() {
            for var i: usize = 0; i < hn; ++i {
                var fid   = (*hg)[hn - 1 - i]
                var *ctx? = self._global_scope->get_context(fid)
                if ctx == &null || ctx->tu == &null {
                    continue
                }

                // EmitCXXHeader skips the entry TU and writes nothing for it.
                // Nor after an error: the bodies it emits need a lowered tree,
                // and sema stops short of lowering once anything fails.
                if !self._ci->diag()->has_errors() {
                    var h = EmitCXXHeader(
                        ctx,
                        unwrap!(self._ci->pp())->get_symbol_table(),
                        self._global_scope->instances(),
                    )

                    h.line_directives = fe->emit_header_lines || fe->emit_header_layout
                    h.layout          = fe->emit_header_layout
                    if h.write(fe->emit_headers) {
                        var docs: string = ""
                        if h.layout {
                            docs = f" (doc comments: {h.docs_placed} in place, {h.docs_prelude} on a forward declaration, {h.docs_dropped} dropped; out-of-line bodies: {h.bodies_dropped} left out, {h.bodies_needed} kept as needed)"
                        }

                        kairo::Logger::info(
                            kairo::Logger::Stage::Driver,
                            f"emitted header {h.path_under(fe->emit_headers)}" + docs,
                        )
                    } else if h.render().size() > 0 {
                        // write() is false both for a TU with no header (the entry
                        // TU) and for a failed write; only the second has text. An
                        // unwritable --emit-headers dir is an error, not a
                        // silent exit 0.
                        self._ci->diag()->report(
                            DiagID::U022E,
                            f"cannot write C++ header '{h.path_under(fe->emit_headers)}'",
                        ).emit()
                    }
                }
            }
        }

        // The set names this compile's decls by address: a later compile in
        // the same process must not read it. The next input recomputes it.
        EmitPlan::clear_borrowed()

        // TODO(sema): full pipeline once N/T/checks land: Sema(ctx, gs).run().
        return true
    }

    /// Sema again for `fids` alone, in an instance whose first
    /// check is done (Tooling/LiveCheck.k): each of them has been
    /// re-read, re-preprocessed and re-parsed, and every other file
    /// of the graph is as its own Sema left it.
    ///
    /// What _sema does, for a part of the graph: the header set
    /// of each file joined and indexed and its ffi imports stamped,
    /// the prelude import, the visibility stamp, then the files'
    /// import groups in import order on this thread, each to the
    /// end of its Sema (its own effect table and mint ranks, after
    /// every rank of the first check). The files' old interface
    /// facts are replaced.
    ///
    /// **Precondition:** `fids` is closed under "imports one of them": no file left out
    /// points into one that is in.
    pub fn refresh(self, fids: [const u32;]) -> string {
        self.refresh_detail  = ""
        self.refresh_checked = false
        var t         = self.cost.tick()
        var *fe       = &self._ci->invocation()->frontend
        var sema_opts = PrintOptions::diag()
        var *hc?      = self._ci->headers()
        if hc != &null {
            hc->wait_all()
            for var fid: u32 in fids {
                var *hctx? = self._global_scope->get_context(fid)
                if hctx == &null {
                    continue
                }

                var *htu? = hctx->tu
                if htu == &null || htu->header_set == &null {
                    continue
                }

                var unsafe *view = unsafe (htu->header_set as unsafe *HeaderSet)
                var unsafe *hs   = view
                if view->shared != &null {
                    hs = view->shared
                }

                unwrap!(self._ci->header_index())->index(hs)
                hs->drain_diags(self._ci->diag(), self._ci->sm())
                self._attach_ffi_edges(htu, hctx, hs, view)
                htu->header_set = unsafe (hs as unsafe *void)
            }
        }

        var afid = self._alloc_module_fid()
        for var fid: u32 in fids {
            self._inject_prelude_one(fid, afid)
            var *vctx? = self._global_scope->get_context(fid)
            if vctx != &null && vctx->tu != &null {
                stamp_tu_visibility(vctx->tu)
            }
        }

        self.cost.add(StepPhase::Attach, &t, fids.size())

        // The interface hashes the files have now, by DeclId: _sema_finish
        // replaces their facts in place, and a record whose C++ stand-in is
        // adopted must still have the layout it was declared with. Of a
        // tiered re-check, retract() took them.
        var old_i           = llvm::StringMap<u32>()
        var old_v: [string]
        if !self.tiered {
            self._hash_facts(fids, &old_i, &old_v)
        }

        self.cost.add(StepPhase::Layouts, &t, 0)

        // A re-read file with the import lines it had can still import
        // another file: its first `@create` adds alloc.k
        // (_add_prelude_imports). The order is then another one.
        for var fid: u32 in fids {
            var it = self._place.find(fid as u64)
            if it != self._place.end()
                && self._graph_imports(fid) != self._place_on[it->second as usize] {
                self._place.clear()
                self._place_on.clear()
                break
            }
        }

        var order  = self.order_of(fids)
        var groups = ImportGroups()
        groups.build(order, self._global_scope)
        // the edges may have changed since the last run: never a stale table
        self._reach.build(groups.fids, groups.starts, self._global_scope)
        t = self.cost.tick()
        var effects:   EffectTable
        var ngroups                     = ((groups.starts.size() - 1) as u64)
        var *reg                        = self._global_scope->instances()
        var rank_base                   = reg->reserve_ranks(ngroups)
        var relive:    [*InstanceEntry]
        var relive_at: [SourceRange]
        reg->relive_log = unsafe &relive
        reg->relive_at  = unsafe &relive_at
        for var g: usize = 0; g + 1 < groups.starts.size(); ++g {
            var members: [u32]
            for var k: usize = (groups.starts[g]); k < (groups.starts[g + 1]); ++k {
                members.push(groups.fids[k])
            }

            var slot = SemaSlot()
            slot.rank = group_rank(rank_base, g as u64)
            slot.enter()
            self._sema_group(&members, &effects, false, false, sema_opts)

            SemaSlot::leave()
        }

        reg->relive_log = &null
        reg->relive_at  = &null
        reg->set_floor_rank(group_rank(rank_base, ngroups))
        self.cost.add(StepPhase::Sema, &t, fids.size())
        self.refresh_checked = true

        // An instance's once-only reports belong to its FIRST use in the
        // order files are checked. Two ways a re-check of some files can
        // have moved that, each a result a fresh run would not print:
        //  - an entry the set had made live was re-armed and nothing of the
        //    re-check made it live again: its first use is now a kept
        //    file's, which was not re-checked;
        //  - a file of the set used an entry a kept file made live, from a
        //    place earlier in the order than that file.
        if self.tiered {
            // Judged at tier_finish: a later slice may be the one that
            // uses it. Noted here, while this slice's uses are known: made
            // live from a file of its retraction's set, or used (already
            // live) from one.
            for var i: usize = 0; i < self._rearmed.size(); ++i {
                if self._rearm_ok[i] != 0 {
                    continue
                }

                var *re   = self._rearmed[i]
                var *rset = &self._tt_sets[self._rearm_set[i] as usize]
                if re->depth != 0
                    && re->use_at.is_valid()
                    && _fid_in(
                        rset,
                        self._ci->sm()->resolve(re->use_at.start).fid as u32,
                    ) {
                    self._rearm_ok[i] = (1 as u8)
                    continue
                }

                self.cost.count(StepPhase::FirstUse, relive.size())
                for var k: usize = 0; k < relive.size(); ++k {
                    if relive[k] == re
                        && relive_at[k].is_valid()
                        && _fid_in(
                            rset,
                            self._ci->sm()->resolve(relive_at[k].start).fid as u32,
                        ) {
                        self._rearm_ok[i] = (1 as u8)
                        break
                    }
                }
            }
        } else {
            for var i: usize = 0; i < self._rearmed.size(); ++i {
                if self._rearmed[i]->depth == 0 {
                    var *re = self._rearmed[i]
                    var what = if (re->primary != &null) => (incr_decl_id(
                                   re->primary,
                                   unwrap!(self._ci->pp())->get_symbol_table(),
                               ))
                               else => "?"
                    self.refresh_detail = what + f" ({self._rearmed_was[i]})"
                    return "an instance the edited files used first is now used first by a kept file"
                }
            }
        }

        // Not `alone`: the files that import this one were not retracted, so
        // an instance one of them was first to use is still live here.
        for var i: usize = 0; i < relive.size() && !self.alone; ++i {
            if relive[i]->primary != &null && decl_is_imported(relive[i]->primary) {
                continue
            }

            var mine = self._drain_place(relive_at[i])
            var its  = self._drain_place(relive[i]->use_at)
            if mine != usize::MAX && its != usize::MAX && mine < its {
                return "the edited files now use an instance before the kept file that used it first"
            }
        }

        self.cost.add(StepPhase::FirstUse, &t, 0)

        // A C++ stand-in a re-read record adopted keeps the layout clang
        // was given the first time: the record's interface hash, which is
        // its layout, has to be the one it had.
        var *freg?       = self._ci->foreign_registry()
        var from:  usize = if (self.tiered) => self._adopted_ok else => 0
        if freg != &null && freg->adopted.size() > from {
            // In slices, the record may have been re-read by an earlier
            // one: the files the records are in, as they stand.
            var homes: [u32]
            var seen         = llvm::DenseSet<u64>()
            for var i: usize = from; self.tiered && i < freg->adopted.size(); ++i {
                var home = incr_home_fid(freg->adopted[i])
                if self._tt_old_f.contains(home as u64) && seen.insert(home as u64).second {
                    homes.push(home)
                }
            }

            var new_i           = llvm::StringMap<u32>()
            var new_v: [string]
            if self.tiered {
                self._hash_facts(homes, &new_i, &new_v)
            } else {
                self._hash_facts(fids, &new_i, &new_v)
            }

            for var i: usize = from; i < freg->adopted.size(); ++i {
                var id = incr_decl_id(
                    freg->adopted[i],
                    unwrap!(self._ci->pp())->get_symbol_table(),
                )

                var b = new_i.find(kairo::sref(id))
                if self.tiered {
                    var ta = self._tt_old_i.find(kairo::sref(id))
                    if ta == self._tt_old_i.end()
                        || b == new_i.end()
                        || self._tt_old_v[ta->second as usize] != new_v[b->second as usize] {
                        return "a record handed to a C++ template changed its layout: " + id
                    }

                    continue
                }

                var a = old_i.find(kairo::sref(id))
                if a == old_i.end()
                    || b == new_i.end()
                    || old_v[a->second as usize] != new_v[b->second as usize] {
                    return "a record handed to a C++ template changed its layout: " + id
                }
            }

            self._adopted_ok = freg->adopted.size()
        }

        self.cost.add(StepPhase::Layouts, &t, 0)
        if !self.tiered {
            self.check_spec_overlaps()
        }

        if (!self.tiered) && ((!fe->dump_interface.is_empty()) || (!fe->dump_deps.is_empty())) {
            self._dump_incremental(fe->dump_interface, fe->dump_deps)
        }

        return ""
    }

    /// SC333E for every class method whose specializations are all known
    /// (MemberSpecOverlap). Driver thread, after the last import group: the
    /// files that specialize one method need not import each other, so no
    /// group's own Sema sees them all. An overlap is reported in the file of
    /// the specialization it names, and once: that one is then poisoned.
    ///
    /// Every specialized method of the build is asked, so a re-check in slices
    /// does it once, with its queue empty (LiveCheck::_tier_redo): a file that
    /// specializes a method is queued with its importers, each of them could
    /// specialize it too, and until the last is done nothing is settled
    /// (_specs_known).
    pub fn check_spec_overlaps(self) {
        self.overlap_files.clear()
        var t                    = self.cost.tick()
        var *insts               = self._global_scope->instances()
        var prims: [*Decl]
        var found: [SpecOverlap]
        insts->fn_spec_primaries(&prims)
        for var i: usize = 0; i < prims.size(); ++i {
            var here: [SpecOverlap]
            member_spec_overlaps(prims[i], self._global_scope, &here)
            if here.is_empty() || !self._specs_known(Speller::fid_of(prims[i])) {
                continue
            }

            for *o in here {
                found.push(*o)
            }
        }

        // the registry's order follows addresses
        found.sort_by(
            fn (a: *const SpecOverlap, b: *const SpecOverlap) || -> Ordering = overlap_place(a) <=> overlap_place(b),
        )

        var unsafe *fdc = unsafe (self._ci->invocation()->frontend.file_diags as unsafe *FileDiagConsumer)
        for *o in found {
            var *ctx? = self._global_scope->get_context(
                Speller::fid_of(o->spec),
            )

            if ctx == &null {
                continue
            }

            var name = ctx->sm->get_filename(ctx->fid)
            if fdc != &null {
                fdc->enter(name)
            }

            report_overlap(o, &ctx->diag_sink)
            ctx->diag_sink.drain_into(self._ci->diag(), ctx->sm)
            if fdc != &null {
                fdc->current = ""
            }

            ctx->sema_errored = true
            self._clean_closure.clear()
            o->spec->poison()
            if !(name in self.overlap_files) {
                self.overlap_files.push(name.copy())
            }
        }

        self.cost.add(StepPhase::Overlaps, &t, prims.size())
    }

    /// Every file that can specialize a method of a class file `home`
    /// declares has paired its specializations. Such a file imports `home`; one
    /// that stopped before its types resolved, that a live check has yet to
    /// re-check, or that is a later input of the batch may hold the
    /// specialization that resolves an overlap. This action generating
    /// `home`'s code settles it as far as the inputs go: the bodies are
    /// written now.
    priv fn _specs_known(self, home: u32) -> bool {
        for var fid: u32 in self._global_scope->all_fids() {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null || ctx->tu == &null || ctx->sema_typed || unwrap!(ctx->tu)->is_foreign {
                continue
            }

            if fid == home || imports_walk(self._global_scope, fid, home, false) {
                return false
            }
        }

        var *inv = self._ci->invocation()
        if self._ci->kairo_only_input_count() < 2
            || (!inv->frontend.stops_at_sema()
                && self._ci->diag()->error_count() == self.errors_at_start
                && home in self._fids) {
            return true
        }

        for var i: usize = 0; i < inv->input_files.size(); ++i {
            if classify_input(inv->input_files[i], inv->input_lang(i)).cls != InputClass::Kairo {
                continue
            }

            var fid = self._ci->sm()->find_fid(Path(inv->input_files[i]))
            if fid == u32::MAX {
                continue
            }

            var *ctx? = self._global_scope->get_context(fid)
            if ctx != &null && ctx->tu != &null {
                continue
            }

            // reach() leaves out the prelude, which every file imports
            if self._global_scope->is_builtin_fid(home)
                || home in unwrap!(self._ci->pp())->reach(fid) {
                return false
            }
        }

        return true
    }

    /// `facts` are `fid`'s, in the place of the ones its last check left:
    /// no other file's are touched, and no file has two. Returns the place.
    priv fn _put_facts(self, fid: u32, facts: FileFacts) -> usize {
        self.cost.count(StepPhase::Facts, 1)
        var it = self._incr_at.find(fid as u64)
        if it != self._incr_at.end() {
            self._incr[it->second as usize] = facts
            return it->second as usize
        }

        self._incr_at[fid as u64] = (self._incr.size() as u64)
        self._incr.push(facts)
        return self._incr.size() - 1
    }

    /// _facts_hashes of the facts `fids` have now, in the order the first
    /// check wrote them: two files' hashes under one id join in it.
    priv fn _hash_facts(self, fids: [const u32;], at: *llvm::StringMap<u32>, vals: *[string]) {
        var places: [u64]
        for var fid: u32 in fids {
            var it = self._incr_at.find(fid as u64)
            if it != self._incr_at.end() {
                places.push(it->second)
            }
        }

        places.sort()
        for var p: u64 in places {
            _facts_hashes(&self._incr[p as usize], at, vals)
        }

        self.cost.count(StepPhase::Layouts, places.size())
    }

    /// every slice of a tiered re-check is done: what refresh()
    /// decides at its end when it is handed the whole set. "" when
    /// the result stands; otherwise why it takes a full check.
    pub fn tier_finish(self) -> string {
        var why = ""
        for var i: usize = 0; i < self._rearmed.size() && why.is_empty(); ++i {
            if self._rearm_ok[i] == 0 {
                var *re = self._rearmed[i]
                var what = if (re->primary != &null) => (incr_decl_id(
                               re->primary,
                               unwrap!(self._ci->pp())->get_symbol_table(),
                           ))
                           else => "?"
                self.refresh_detail = what + f" ({self._rearmed_was[i]})"
                why = "an instance the edited files used first is now used first by a kept file"
            }
        }

        self._rearmed.clear()
        self._rearmed_was.clear()
        self._rearm_set.clear()
        self._rearm_ok.clear()
        self._tt_sets.clear()
        self._tt_old_i.clear()
        self._tt_old_v.clear()
        self._tt_old_f.clear()
        self._tt_first_prim.clear()
        self._tt_first_fid.clear()
        self._tt_first_entry.clear()
        if !why.is_empty() {
            return why
        }

        var *fe = &self._ci->invocation()->frontend
        if (!fe->dump_interface.is_empty()) || (!fe->dump_deps.is_empty()) {
            self._dump_incremental(fe->dump_interface, fe->dump_deps)
        }

        return ""
    }

    /// The primaries whose instances `fid`'s Sema asked for, from its
    /// dependency log (DepLog::bodies), into `out`.
    priv fn _bodies_of(self, fid: u32, out: *llvm::DenseSet<u64>) {
        var *c? = self._global_scope->get_context(fid)
        if c == &null || c->tu == &null || unwrap!(c->tu)->dep_log == &null {
            return
        }

        for var i: usize = 0; i < unwrap!(c->tu)->dep_log->bodies.size(); ++i {
            out->insert(unwrap!(c->tu)->dep_log->bodies[i])
        }
    }

    /// may the queued files `ahead` be re-checked before the files
    /// that precede them in Sema's order (a tool's open buffer and
    /// what it imports)? An instance's once-only reports belong to
    /// its first use in that order, so a file that was the first
    /// user of an instance `ahead` also names must go before it:
    /// those still queued are appended to `first` (the caller adds
    /// them and asks again). False when the order cannot be kept:
    /// such an instance has no first user any more (an edited file
    /// stopped naming it), and which file is next is not known
    /// before the files between are re-checked.
    ///
    /// Read from what the retractions recorded (the instance's
    /// primary and the file of its first use) and from the
    /// dependency logs of `ahead`'s OLD trees, which name the
    /// primaries they instantiate; their text has not changed, so
    /// they will ask for the same. By primary, not by instance:
    /// too many files go first, never too few, except that an
    /// edited file is taken to name an instance still when it
    /// names another of the same primary. refresh() / tier_finish
    /// still judge every first use afterwards; a miss here is a
    /// full check there, not a wrong result.
    pub fn prefer_first_users(self,
                              ahead:  [u32],
                              queued: [u32],
                              edited: [u32],
                              first:  *[u32]) -> bool {
        var bodies = llvm::DenseSet<u64>()
        for var f: u32 in ahead {
            self._bodies_of(f, &bodies)
        }

        for var i: usize = 0; i < self._tt_first_prim.size(); ++i {
            if !bodies.contains(self._tt_first_prim[i]) {
                continue
            }

            var fid = self._tt_first_fid[i]
            if _fid_in(&ahead, fid) {
                continue
            }

            if _fid_in(&queued, fid) {
                if !_fid_in(first, fid) {
                    first->push(fid)
                }

                continue
            }

            // Its first user is re-checked. Re-armed: it is live again, or
            // nobody has named it since.
            var *e? = self._tt_first_entry[i]
            if e != &null {
                if e->depth == 0 {
                    return false
                }

                continue
            }

            // Dropped: an importer re-read with its text unchanged names it
            // again; an edited file does when its new tree still asks for
            // the primary.
            if _fid_in(&edited, fid) {
                var now = llvm::DenseSet<u64>()
                self._bodies_of(fid, &now)
                if !now.contains(self._tt_first_prim[i]) {
                    return false
                }
            }
        }

        return true
    }

    /// `fids` group by group, as the sema loop runs them: each import
    /// cycle's members together, each group after every group it imports
    /// (ImportGroups over order_of). order_of alone breaks a cycle at one
    /// file, which then stands BEFORE files outside the cycle that it
    /// imports; in this order the first file's group imports nothing else
    /// of the list.
    pub fn group_order_of(self, fids: [const u32;]) -> [u32] {
        var order: [u32]
        for *f in self.order_of(fids) {
            order.push(*f)
        }

        var groups = ImportGroups()
        groups.build(order, self._global_scope)
        var out: [u32]
        for *f in groups.fids {
            out.push(*f)
        }

        return out
    }

    /// KAIRO_LIVE_DEBUG: the stores retract() purges hold nothing of a
    /// replaced tree (Sema/Incremental/Retract.k, verify_retired). How
    /// many they do hold.
    pub fn verify_retired(self) -> usize {
        return verify_retired(
            self._global_scope,
            self._ci->foreign_registry(),
            self._ci->retired,
        )
    }

    /// every address of the replaced trees (`dead`: their arena
    /// blocks) leaves the build-wide stores that are keyed by one or
    /// hold one: the canonical type table, the conformance rows,
    /// the dropped instances. After it CompilerInstance::
    /// release_retired may free them. Says what went, for a log.
    ///
    /// **Precondition:** every file of every retraction has been re-checked (no queued
    /// file holds an old tree) and tier_finish / refresh accepted the
    /// result.
    pub fn sweep_retired(self, dead: *kairo::AddrRanges) -> string {
        var shells = llvm::DenseSet<u64>()
        var types  = llvm::DenseSet<u64>()
        var *reg   = self._global_scope->instances()
        reg->dead_shells(&shells)
        var nt = self._global_scope->types()->sweep(
            dead,
            &shells,
            &types,
            false,
        )

        var nr = reg->sweep_dead(dead, &types, false)
        return f"{nt} canonical types, {nr} conformance rows, {shells.size()} instance nodes"
    }

    /// `fids` in the order their Sema runs (import order over the graph).
    pub fn order_of(self, fids: [const u32;]) -> [u32] {
        if self._place.empty() {
            var order = self._import_order()
            for var i: usize = 0; i < order.size(); ++i {
                self._place[order[i] as u64] = (i as u64)
            }

            for var f: u32 in order {
                self._place_on.push(self._graph_imports(f))
            }
        }

        var t           = self.cost.tick()
        var keys: [u64]
        for var f: u32 in fids {
            var it = self._place.find(f as u64)
            if it != self._place.end() {
                keys.push(it->second << 32 | (f as u64))
            }
        }

        keys.sort()
        var out: [u32]
        for var k: u64 in keys {
            out.push((k & 0xFFFFFFFF) as u32)
        }

        self.cost.add(StepPhase::Order, &t, out.size())
        return out
    }

    /// What _import_order reads of `fid`: the other files of the graph it
    /// has an import edge to, sorted, one entry per edge.
    priv fn _graph_imports(self, fid: u32) -> [u32] {
        var out:  [u32]
        var *ctx?       = self._global_scope->get_context(fid)
        if ctx == &null || ctx->tu == &null {
            return out
        }

        for var i: usize = 0; i < unwrap!(ctx->tu)->import_edges.size(); ++i {
            var *e = unwrap!(ctx->tu)->import_edges.get(i)
            if !is_null_addr(e)
                && e->target_fid != fid
                && self._place.find(e->target_fid as u64) != self._place.end() {
                out.push(e->target_fid)
            }
        }

        out.sort()
        return out
    }

    /// why `set` cannot be re-checked by refresh(), "" when it
    /// can. Asked on the files' CHECKED trees, before they are
    /// re-read.
    ///
    /// Each reason is something a file of the set wrote into
    /// state that outlives its tree and that nothing takes back
    /// out: such an edit is a full check.
    pub fn refresh_blocker(self, const set: [u32]) -> string {
        for var fid: u32 in set {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null || ctx->tu == &null {
                return "a file of the refresh set was never checked"
            }

            var *tu? = ctx->tu
            // The registry's specialization tables match every use in the
            // build, and hold the declaration.
            var exts: [*Decl]
            if _refresh_specs(unwrap!(tu), &exts) {
                return "a file that declares a specialization: " + Path(
                    ctx->sm->get_filename(fid),
                ).filename()
            }

            // An out-of-line definition is spliced into the redeclaration
            // ring of a class another file declares.
            for var i: usize = 0; i < unwrap!(tu)->out_of_line.size(); ++i {
                var *d = *unwrap!(tu)->out_of_line.get(i)
                if is_null_addr(d) || d->semantic_dc == &null {
                    continue
                }

                var *home? = tu_of(d->semantic_dc)
                var inside = false
                for var f: u32 in set {
                    var *c? = self._global_scope->get_context(f)
                    if c != &null && c->tu == home {
                        inside = true
                    }
                }

                if !inside {
                    return "a file that defines another file's member out of line: " + Path(
                        ctx->sm->get_filename(fid),
                    ).filename()
                }
            }
        }

        return ""
    }

    /// The header set `fid`'s ffi imports are checked against (the
    /// build's shared one when its list was merged into it), or null.
    pub fn header_set_of(self, fid: u32) -> unsafe *void {
        var *ctx? = self._global_scope->get_context(fid)
        if ctx == &null || ctx->tu == &null || unwrap!(ctx->tu)->header_set == &null {
            return &null
        }

        var unsafe *view = unsafe (unwrap!(ctx->tu)->header_set as unsafe *HeaderSet)
        if view->shared != &null {
            return unsafe (view->shared as unsafe *void)
        }

        return unsafe (view as unsafe *void)
    }

    /// before `set` is re-read: its files are taken out of the
    /// build-wide stores that outlive a tree.
    pub fn retract(self, const set: [u32]) -> RetractStats {
        // their specializations leave the registry below, so they are not
        // known again until each file is re-checked (_specs_known)
        for var f: u32 in set {
            var *ctx? = self._global_scope->get_context(f)
            if ctx != &null {
                ctx->sema_typed = false
            }
        }

        // The layouts the set's records have, while its facts are the old
        // ones: a slice compares against them whenever it runs.
        if self.tiered {
            var fresh: [u32]
            for var f: u32 in set {
                if self._tt_old_f.insert(f as u64).second {
                    fresh.push(f)
                }
            }

            self._hash_facts(fresh, &self._tt_old_i, &self._tt_old_v)
        }

        self._adopted_ok = 0 // retract_files empties the list
        var st = retract_files(
            self._global_scope,
            self._ci->sm(),
            self._ci->foreign_registry(),
            set,
        )

        if !self.tiered {
            self._rearmed = st.rearmed_list.copy()
            self._rearmed_was.clear()
            for var i: usize = 0; i < st.rearmed_was.size(); ++i {
                self._rearmed_was.push(st.rearmed_was[i].copy())
            }

            return st
        }

        // An entry an earlier retraction re-armed and this one dropped has
        // nothing left to report.
        var gone = llvm::DenseSet<u64>()
        for var i: usize = 0; i < st.dropped_list.size(); ++i {
            gone.insert(st.dropped_list[i] as usize as u64)
        }

        for var i: usize = 0; i < self._rearmed.size(); ++i {
            if gone.contains(self._rearmed[i] as usize as u64) {
                self._rearm_ok[i] = (1 as u8)
            }
        }

        for var i: usize = 0; i < st.first_prim.size(); ++i {
            self._tt_first_prim.push(st.first_prim[i])
            self._tt_first_fid.push(st.first_fid[i])
            self._tt_first_entry.push(st.first_entry[i])
        }

        self._tt_sets.push(set.copy())
        for var i: usize = 0; i < st.rearmed_list.size(); ++i {
            self._rearmed.push(st.rearmed_list[i])
            self._rearmed_was.push(st.rearmed_was[i].copy())
            self._rearm_set.push((self._tt_sets.size() - 1) as u64)
            self._rearm_ok.push(0 as u8)
        }

        return st
    }

    /// The place of the file of `at` in the order files are drained (a
    /// first check's order, kept by the per-file diagnostics); usize::MAX
    /// when unknown.
    priv fn _drain_place(self, at: SourceRange) -> usize {
        var unsafe *fdc = unsafe (self._ci->invocation()->frontend.file_diags as unsafe *FileDiagConsumer)
        if fdc == &null || !at.is_valid() {
            return usize::MAX
        }

        // The list names each file once and only grows.
        for var i: usize = self._drain_at.size() as usize; i < fdc->order.size(); ++i {
            self._drain_at.try_emplace(kairo::sref(fdc->order[i]), i as u32)
        }

        self.cost.count(StepPhase::FirstUse, 1)
        var name = self._ci->sm()->get_filename(at.start)
        var it   = self._drain_at.find(kairo::sref(name))
        return if (it != self._drain_at.end()) => (it->second as usize) else => usize::MAX
    }

    /// the files that must join `set` because a file of it
    /// extends a record they declare: an extension is visible in the
    /// extended record's own file whether that file imports it or
    /// not (MemberLookup's visibility rule), so that file reads the
    /// set and is re-checked with it. Appended to `out`, each once;
    /// the caller adds their importers and asks again.
    pub fn refresh_extends(self, set: [const u32;], out: *[u32]) {
        for var fid: u32 in set {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null || ctx->tu == &null {
                continue
            }

            var exts: [*Decl]
            _refresh_specs(
                unwrap!(ctx->tu),
                &exts,
            )

            for var i: usize = 0; i < exts.size(); ++i {
                var *e  = cast<Declarations::ExtensionDecl>(exts[i])
                var *c? = e->target
                if c != &null && c->canonical != &null {
                    c = c->canonical
                }

                if c != &null && isa<QualifiedType>(c) {
                    c = cast<QualifiedType>(c)->inner
                    if c != &null && c->canonical != &null {
                        c = c->canonical
                    }
                }

                if c == &null || !isa<RecordType>(c) || cast<RecordType>(c)->decl == &null {
                    continue
                }

                var *home? = NameLookup::ctx_of(cast<RecordType>(c)->decl)
                if home == &null || home->tu == &null || unwrap!(home->tu)->is_foreign {
                    continue
                }

                var have = false
                for var f: u32 in set {
                    if f == home->fid {
                        have = true
                    }
                }

                for var k: usize = 0; k < out->size(); ++k {
                    if (*out)[k] == home->fid {
                        have = true
                    }
                }

                if !have {
                    out->push(home->fid)
                }
            }
        }
    }

    /// The prelude import of one non-builtin file, as _sema injects it for
    /// every file of a first check (see there for why it is a real
    /// ImportDecl and why it is stamped rather than resolved). `afid` is
    /// _alloc_module_fid's answer.
    priv fn _inject_prelude_one(self, fid: u32, afid: u32) {
        var bfid = self._global_scope->builtin_fid()
        if bfid == u32::MAX || fid == bfid || self._ci->invocation()->pp.no_builtins {
            return
        }

        var *pctx? = self._global_scope->get_context(fid)
        if pctx == &null || pctx->tu == &null || unwrap!(pctx->tu)->is_foreign {
            return
        }

        self._add_prelude_imports(pctx, fid, bfid, afid)
    }

    /// alloc.k (`builtin::base::alloc`) among this action's files, when the
    /// PP put it in the graph for a file that writes `@create` / `@destroy`;
    /// u32::MAX when it is not there.
    priv fn _alloc_module_fid(self) -> u32 {
        var *sym    = unwrap!(self._ci->pp())->get_symbol_table()
        var s_root  = sym->intern(builtin_root_name())
        var s_base  = sym->intern("base")
        var s_alloc = sym->intern("alloc")
        for var i: usize = 0; i < self._fids.size(); ++i {
            var *actx? = self._global_scope->get_context(self._fids[i])
            if actx == &null {
                continue
            }

            var *asg = &actx->module_base.segments
            if asg->size() != 3 {
                continue
            }

            if (*asg)[0].name == s_root && (*asg)[1].name == s_base && (*asg)[2].name == s_alloc {
                return self._fids[i]
            }
        }

        return u32::MAX
    }

    /// `fid` writes `@create` or its like and alloc.k, which declares what
    /// that calls, is no file of the graph: no file wrote one when the graph
    /// was loaded.
    pub fn lacks_alloc_module(self, fid: u32) -> bool {
        var *ctx? = self._global_scope->get_context(fid)
        return ctx != &null
            && ctx->tu != &null
            && unwrap!(ctx->tu)->has_alloc_sugar
            && !self._ci->invocation()->pp.no_builtins
            && self._alloc_module_fid() == u32::MAX
    }

    /// The file `fid`'s prelude imports, on `pctx`'s TU: a wildcard import
    /// of the builtin root `bfid`, and, for a file that writes `@create` /
    /// `@destroy`, one of alloc.k (`afid`), each with its ImportEdge.
    ///
    /// Both sit at the file's start. The sugar lowers to alloc.k's create /
    /// destroy pre-bound (AllocSugarDesugar), so the TU must be typed AFTER
    /// alloc.k, whose N fills the lang item: the edge orders that
    /// (_import_order reads import_edges). That ImportDecl binds
    /// NO name: it is plain, with no path segments, so phase I's _fold_plain has
    /// no handle to bind, and a hand-written `create<T>()` with no import
    /// is still undeclared.
    priv fn _add_prelude_imports(self, pctx: *ASTContext, fid: u32, bfid: u32, afid: u32) {
        var *ptu = unwrap!(pctx->tu)
        self._push_prelude_import(pctx, ptu, fid, bfid, true)
        if afid == u32::MAX || afid == fid || !ptu->has_alloc_sugar {
            return
        }

        self._push_prelude_import(pctx, ptu, fid, afid, false)
    }

    /// One injected import of `target` at the start of `fid` (`pctx`'s
    /// TU `tu`): an ImportDecl marked is_prelude, stamped with
    /// resolved_fid, and its ImportEdge. The builtin prelude, the
    /// alloc.k edge and each --prelude / --force-include file come
    /// through here.
    ///
    /// Once per preprocess: the TU, its imports and edges live in
    /// pp_alloc and survive a Parsing release, so a second Sema run over
    /// a kept TU (a re-parse of a kept preprocess, an input given twice)
    /// finds the first push and adds nothing. Two would fold the same
    /// file twice into the overlay and grow the TU on every run.
    priv fn _push_prelude_import(self,
                                 pctx:     *ASTContext,
                                 tu:       *TranslationUnit,
                                 fid:      u32,
                                 target:   u32,
                                 wildcard: bool) {
        for var i: usize = 0; i < tu->imports.size(); ++i {
            var **slot = tu->imports.at(i)
            if is_null_addr(slot) {
                continue
            }

            var *old? = dyn_cast<Declarations::ImportDecl>(*slot)
            if old != &null
                && old->is_prelude
                && old->resolved_fid == target
                && old->is_wildcard == wildcard {
                return
            }
        }

        var rng = SourceRange::invalid()
        if !is_null_addr(pctx->sm) {
            var loc = pctx->sm->get_loc(fid, 0)
            rng = SourceRange(loc, loc)
        }

        var *id = Declarations::ImportDecl::create(
            pctx,
            rng,
            Declarations::ImportKind::Native,
        )

        id->is_wildcard    = wildcard
        id->is_prelude     = true
        id->resolved_fid   = target
        id->file_seg_count = 1
        tu->imports.push(id)
        var edge = ImportEdge{}
        edge.target_fid = target
        edge.decl       = id
        tu->import_edges.push(edge)
    }

    /// Stamp every ffi ImportDecl of `tu` with what its header resolved to in
    /// `hs`: resolved_fid (the header's own fid), the closure fids phase I folds,
    /// and one ImportEdge per closure header, so the import graph (importers_of,
    /// release's inbound-edge guard) sees a header the way it sees a Kairo file.
    /// A spelling clang never resolved leaves resolved_fid 0 and no edges.
    /// `hs` is the set the TU's headers were parsed in; `view` the TU's own
    /// list, which is `hs` unless the build parsed every list as one:
    /// then a spelling is first resolved as the view's own parse resolved it.
    priv fn _attach_ffi_edges(self,
                              tu:   *TranslationUnit,
                              ctx:  *ASTContext,
                              hs:   unsafe *HeaderSet,
                              view: unsafe *HeaderSet) {
        for var i: usize = 0; i < tu->imports.size(); ++i {
            var **slot = tu->imports.at(i)
            if is_null_addr(slot) {
                continue
            }

            var *id? = dyn_cast<Declarations::ImportDecl>(*slot)
            if id == &null || !id->has_ffi_linkage() {
                continue
            }

            // Before the stamp-once skip: each action reports it for its link.
            var hdr = HeaderSet::unquote(ctx->get_spelling(id->header))
            if hdr == "pthread.h" {
                self.result.ffi_pthread = true
            }

            // A fid shared by two inputs' graphs reaches here twice; stamp once.
            if id->ffi_closure_fids.size() > 0 {
                continue
            }

            var key = hdr.copy()
            if view != hs {
                key = HeaderSetCache::resolve_spelling(view, hdr.copy())
            }

            var unsafe *ks = hs->closure_kfids(key)
            unwrap!(id)->ffi_macro_only = hs->closure_macro_only(key)
            // a header only a macro edge reaches is no import edge: those
            // edges follow which other header lists share the parse, and the
            // import graph is the codegen plan's and the object cache key's
            // (a name used from one is in the key as a token's file anyway)
            var included = ks->size() - (unwrap!(id)->ffi_macro_only as usize)
            for var p: usize = 0; p < ks->size(); ++p {
                var k = (*ks)[p]
                if unwrap!(id)->ffi_closure_fids.size() == 0 {
                    unwrap!(id)->resolved_fid = k
                }

                unwrap!(id)->ffi_closure_fids.push(k)
                if p >= included {
                    continue
                }

                var e = ImportEdge{}
                e.target_fid = k
                e.decl       = id
                tu->import_edges.push(e)
            }

            unwrap!(id)->file_seg_count = 0
        }
    }

    /// Every fid of the graph, each after everything it imports.
    ///
    /// Reversing `_fids` is not that order: it is a tree walk, so reversed it
    /// puts a later SIBLING first. `module.k` imports `string` before `fmt`
    /// (fmt/fmt_buf.k), and reversed, `fmt` would be typed before `string` had
    /// resolved, so every `s.len` on a `string` came out unknown, without an
    /// error, and reached codegen untyped. A fid is placed once each fid it imports (in this graph)
    /// is placed; imports are acyclic, but should a pass place nothing the rest
    /// go in the old reverse order rather than be dropped.
    priv fn _import_order(self) -> [u32] {
        var t            = self.cost.tick()
        var n            = self._fids.size()
        var order: [u32]
        // Positions p in the reversed _fids walk (fid = _fids[n - 1 - p]).
        // Keyed by the fid WIDENED: an import edge's target_fid can be
        // u32(-1), DenseMap's empty key, and even a find with it asserts.
        var at = llvm::DenseMap<u64, u64>()
        for var i: usize = 0; i < n; ++i {
            at[self._fids[n - 1 - i] as u64] = (i as u64)
        }

        // missing[p]: imports of p (in this graph, not itself) not placed yet.
        // dep_of_at / dep_of: CSR of the reverse edges, dep_of[dep_of_at[q] ..
        // dep_of_at[q + 1]) are the positions importing q.
        var missing:   [usize]
        var edge_dep:  [usize]
        var edge_user: [usize]
        var dep_of_at: [usize]
        var done:      [u8]
        for var i: usize = 0; i < n; ++i {
            missing.push(0)
            dep_of_at.push(0)
            done.push(0)
        }

        dep_of_at.push(0)

        for var i: usize = 0; i < n; ++i {
            var *ctx? = self._global_scope->get_context(self._fids[n - 1 - i])
            var tu: *TranslationUnit? = null
            if ctx != &null {
                tu = ctx->tu
            }

            if tu == &null {
                continue
            }

            for var j: usize = 0; j < tu->import_edges.size(); ++j {
                var *e = tu->import_edges.get(j)
                if is_null_addr(e) {
                    continue
                }

                var it = at.find(e->target_fid as u64)
                if it == at.end() {
                    continue
                }

                var q = (it->second as usize)
                if q == i {
                    continue
                }

                edge_dep.push(q)
                edge_user.push(i)
                missing[i] += 1
                dep_of_at[q + 1] += 1
            }
        }

        for var i: usize = 0; i < n; ++i {
            dep_of_at[i + 1] += dep_of_at[i]
        }

        var fill:   [usize]
        var dep_of: [usize]
        for var i: usize = 0; i < n; ++i {
            fill.push(dep_of_at[i])
        }

        for var k: usize = 0; k < edge_dep.size(); ++k {
            dep_of.push(0)
        }

        for var k: usize = 0; k < edge_dep.size(); ++k {
            dep_of[fill[edge_dep[k]]] = edge_user[k]
            fill[edge_dep[k]] += 1
        }

        // One sweep of the reversed walk is one "pass": a ready position is
        // placed in sweep order, and a position that becomes ready behind the
        // cursor waits for the next sweep (next), one ahead of it is placed in
        // this one (cur). Same order as sweeping repeatedly, in O(n + E log n).
        var cur  = PosHeap()
        var next = PosHeap()
        for var i: usize = 0; i < n; ++i {
            if missing[i] == 0 {
                cur.push(i)
            }
        }

        var scan: usize = 0
        while order.size() < n {
            var p:    usize = 0
            var stuck       = false
            if cur.empty() {
                if !next.empty() {
                    while !next.empty() {
                        cur.push(next.pop())
                    }

                    continue
                }

                // Stuck on an import cycle: break it at ONE file and keep sorting.
                // Placing every remaining file at once in list order would drop the
                // dependency order for the whole rest of the program, and the
                // builtin prelude has a cycle (module.k -> containers -> alloc.k ->
                // module.k for Null), so every program would hit it.
                // ImportGroups keeps each cycle's members together either way.
                while done[scan] != 0 {
                    ++scan
                }

                p     = scan
                stuck = true
            } else {
                p = cur.pop()
            }

            done[p] = 1
            order.push(self._fids[n - 1 - p])
            for var a: usize = dep_of_at[p]; a < dep_of_at[p + 1]; ++a {
                var d = dep_of[a]
                missing[d] -= 1
                if missing[d] != 0 || done[d] != 0 {
                    continue
                }

                if stuck || d > p {
                    cur.push(d)
                } else {
                    next.push(d)
                }
            }
        }

        self.cost.add(StepPhase::Order, &t, n)
        return order
    }

    /// This action's fids in initialization order, the order their objects
    /// link in (Compiler/Spec/Linking.md#initialization-order): a
    /// depth-first walk from the entry file, each file after the files it
    /// imports, a file's imports in the order it writes them (the implicit
    /// prelude imports first, they sit at its start). An import back into
    /// a file whose imports are still being walked (an import cycle) is
    /// skipped, so a cycle's first file runs after the rest of the cycle.
    /// Fids no import edge reaches (a builtin file the scan added for a
    /// type a file names) go first. Unlike _import_order, which types
    /// siblings in reverse discovery order, this one follows the source.
    priv fn _init_order(self) -> [u32] {
        // Keyed WIDENED: an edge's target can be u32(-1), DenseMap's empty
        // key (_import_order has the same note).
        var at = llvm::DenseMap<u64, u64>()
        var n  = self._fids.size()
        for var i: usize = 0; i < n; ++i {
            at[self._fids[i] as u64] = (i as u64)
        }

        // Each fid's imports as indices: prelude edges, then written order.
        var adj:    [usize]
        var adj_at: [usize]
        for var i: usize = 0; i < n; ++i {
            adj_at.push(adj.size())
            var *ctx? = self._global_scope->get_context(self._fids[i])
            if ctx == &null || ctx->tu == &null {
                continue
            }

            var *tu = unwrap!(ctx->tu)
            for var pass: u8 = 0; pass < 2; ++pass {
                for var j: usize = 0; j < tu->import_edges.size(); ++j {
                    var *e = tu->import_edges.get(j)
                    if is_null_addr(e) {
                        continue
                    }

                    var prelude = e->decl != &null && unwrap!(e->decl)->is_prelude
                    if prelude != (pass == 0) {
                        continue
                    }

                    var it = at.find(e->target_fid as u64)
                    if it != at.end() && (it->second as usize) != i {
                        adj.push(it->second as usize)
                    }
                }
            }
        }

        adj_at.push(adj.size())

        var entry = n
        var it0   = at.find(self._file_id as u64)
        if it0 != at.end() {
            entry = it0->second as usize
        }

        // Roots: what the entry's walk never reaches, in the old reverse
        // tree order, then the entry.
        var reached: [u8]
        for var i: usize = 0; i < n; ++i {
            reached.push(0 as u8)
        }

        if entry < n {
            var stack: [usize]
            stack.push(entry)
            reached[entry] = (1 as u8)
            while stack.size() > 0 {
                var v = stack.remove(stack.size() - 1)
                for var a: usize = adj_at[v]; a < adj_at[v + 1]; ++a {
                    if reached[adj[a]] == (0 as u8) {
                        reached[adj[a]] = (1 as u8)
                        stack.push(adj[a])
                    }
                }
            }
        }

        var roots: [usize]
        for var i: usize = 0; i < n; ++i {
            if reached[n - 1 - i] == (0 as u8) {
                roots.push(n - 1 - i)
            }
        }

        if entry < n {
            roots.push(entry)
        }

        // 0 unseen, 1 on the walk's stack, 2 placed.
        var state: [u8]
        for var i: usize = 0; i < n; ++i {
            state.push(0 as u8)
        }

        var order: [u32]
        for var r: usize in roots {
            if state[r] != (0 as u8) {
                continue
            }

            var stack: [usize]
            var next:  [usize] ///< the next import of stack[k] to walk
            stack.push(r)
            next.push(adj_at[r])
            state[r] = (1 as u8)
            while stack.size() > 0 {
                var top = stack.size() - 1
                var v   = stack[top]
                if next[top] < adj_at[v + 1] {
                    var w = adj[next[top]]
                    next[top] += 1
                    if state[w] == (0 as u8) {
                        state[w] = (1 as u8)
                        stack.push(w)
                        next.push(adj_at[w])
                    }

                    continue
                }

                state[v] = (2 as u8)
                order.push(self._fids[v])
                stack.remove(top)
                next.remove(top)
            }
        }

        return order
    }

    /// Semantic analysis stage: runs the pipeline to its current end (N) over
    /// every fid of this TU's graph, then honors the sema dump flags.
    /// One group of the sema loop (FrontendAction::_sema): every Kairo TU of
    /// `fids` to SemaPhase::Typed, the group's panic sets solved, then each
    /// on to Checked, the lowerings and mono, in `fids`'s order.
    ///
    /// The group's Semas live until the second pass is done, at addresses that
    /// never move: Sema keeps `&self.sc` (and the context `&self.lifecycle`)
    /// from its constructor on, so a growing vector of them by value would
    /// break both. The arena runs their destructors when the group ends, which
    /// for a group of one is where the loop's `sem` would otherwise die.
    priv fn _sema_group(self,
                        fids:          *[u32],
                        effects:       *EffectTable,
                        print_sema:    bool,
                        print_lowered: bool,
                        sema_opts:     PrintOptions) {
        var sems = self._sema_make(*fids)
        self._sema_finish(sems, effects, print_sema, print_lowered, sema_opts)
        for var i: usize = 0; i < sems.size(); ++i {
            if sems[i] != &null {
                @destroy unsafe (sems[i] as *Sema)
            }
        }
    }

    /// One Sema per Kairo TU of a group, in member order. On the heap, one
    /// object each, so its address never moves (Sema keeps `&self.sc`, and the
    /// context keeps `&self.lifecycle`, from its constructor on) and the
    /// parallel driver can hold a group's Semas from its typed checks on a
    /// worker until its late checks on this thread. The caller destroys them.
    priv fn _sema_make(self, const fids: [u32]) -> [unsafe *Sema] {
        var sems: [unsafe *Sema]
        for var i: usize = 0; i < fids.size(); ++i {
            var fid   = (fids)[i]
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null {
                continue
            }

            var *tu? = ctx->tu
            if tu == &null {
                continue
            }

            if tu->is_foreign { // decls came from clang, already resolved; nothing to run.
                continue
            }

            var unsafe *sem = unsafe (@create Sema(ctx, self._global_scope) as unsafe *Sema)
            sem->sc.foreign  = self._ci->foreign_instantiate() // before any pass captures &sem->sc.
            sem->sc.builtins = self._ci->builtins()
            sem->sc.reach    = &self._reach
            // The file this action was asked to compile is a root, and may be a
            // script (Compiler/Spec/ScriptMode.md#which-file-is-a-script); a fid reached through its imports, or a
            // `.k` a C++ input includes (discovered), is a module, whose
            // top-level statement nothing would run. The same answer for kcc and
            // every --emit mode: it depends on the command line, not the output.
            sem->sc.script_root = fid == self._file_id && !self.discovered
            sems.push(sem)
        }

        return sems
    }

    /// A group's Sema from wherever its Semas are (a fresh group, or one whose
    /// typed checks before Conformance already ran on a worker) to the
    /// end: the rest of the typed checks, the panic-set barrier, the late
    /// checks, the lowerings, mono, and the diagnostics drained into the
    /// driver's sink. Driver thread, groups in import order.
    priv fn _sema_finish(self,
                         const sems_in: [unsafe *Sema],
                         effects:       *EffectTable,
                         print_sema:    bool,
                         print_lowered: bool,
                         sema_opts:     PrintOptions) {
        var sems = sems_in.copy()
        for var i: usize = 0; i < sems.size(); ++i {
            sems[i]->sc.effects = unsafe (effects as unsafe *void)
        }

        // One TU goes to Typed in one run. The TUs of an
        // import cycle go there in LOCKSTEP, one phase at a time across the
        // group: each phase of one reads what the same phase of the other
        // produced (I folds the other's surface, X calls functions whose
        // parameter types the other's T resolved), and with no order in which
        // every import is finished first, run one TU to Typed ahead of the
        // other and its calls into the other see unresolved types. A TU that
        // stops in a phase (a hard stop in I/N/T) goes no further; the others
        // carry on, as an acyclic importer of it would.
        {
            var _ts = TimeRegion("Sema")
            if sems.size() == 1 {
                // A split run whose front stopped short of the typed
                // checks hit a hard stop there, and a continuation would carry
                // it past the stop; one that finished them continues into
                // Conformance. An unsplit run goes to Typed.
                // One _settle_once stopped after T goes no further.
                if !sems[0]->stopped()
                    && (!sems[0]->split_conformance || sems[0]->checks_front_done()) {
                    sems[0]->run_to(SemaPhase::Typed)
                }
            } else {
                // A group whose front ran on a worker continues where it
                // stopped; phases it finished are skipped. Its Conformance,
                // split off the typed checks there, runs here.
                for var i: usize = 0; i < sems.size(); ++i {
                    sems[i]->split_conformance = false
                }

                sema_lockstep(&sems, false)
            }
        }

        // The barrier. A TU that stopped short of Typed (a hard stop in I/N/T)
        // is not registered: its bodies were never typed, and a call into it
        // says nothing about panics (EffectPropagation, "a set that cannot be
        // known"). A TU that reached Typed with errors is: its poisoned nodes
        // are skipped like everywhere else.
        {
            var _te = TimeRegion("PanicSets")
            sema_sub(9, 0)
            effects->reset()
            for var i: usize = 0; i < sems.size(); ++i {
                var typed = (sems[i]->sc.phase as u8) >= (SemaPhase::Typed as u8)
                sems[i]->sc.ctx->sema_typed = typed
                if typed {
                    effects->add_tu(&sems[i]->sc)
                }
            }

            effects->solve()
        }

        // The TU that declares the Null lang item lowers first: every `T?`
        // in another TU is lowered through its layout, which that TU's
        // EnumLayoutLowering builds. Import order already puts the builtin root
        // ahead of what imports it, except around a cycle: a builtin file the
        // root imports that itself imports alloc.k (which names `T?`) put
        // alloc.k first, and NullTestLowering ICEd on the missing layout.
        var order: [usize]
        for var i: usize = 0; i < sems.size(); ++i {
            var *en? = sems[i]->sc.nullable_enum()
            var *home? = if (en != &null) => (tu_of(en->semantic_dc)) else => &null
            if home != &null && home == sems[i]->sc.tu {
                order.push(i)
                break
            }
        }

        for var i: usize = 0; i < sems.size(); ++i {
            if order.size() > 0 && order[0] == i {
                continue
            }

            order.push(i)
        }

        for var oi: usize = 0; oi < order.size(); ++oi {
            var unsafe *sem             = sems[order[oi]]
            var        ctx: *ASTContext = sem->sc.ctx
            sema_sub(10, oi)
            // Through L, not just the checks: OperatorLowering rewrites every user
            // operator into the call it is, and codegen ICEs on any operator node
            // that reaches it. --type-check-only stops here too, so the lowering
            // schedule runs under it and is exercised by the sema tests.
            // The dump is PINNED at Checked: X's output is what --print-sema is
            // about, and a lowering replaces the very nodes it names (a list
            // literal becomes a ctor call, a cast becomes a construction). Run
            // the rest afterwards; --print-lowered is the same dump on the far
            // side, for asserting what a lowering produced.
            // Splitting the run must not lose the hard stop: a stage that
            // returned false has already halted the pipeline, and re-entering
            // would carry on past it, running the checks and the lowerings over
            // a tree whose names or types never resolved, which is cascade noise
            // by the schedule's own policy (Sema.k::_hard_stop). A TU that
            // stopped before Typed is not continued at all; one that reached it
            // runs the late checks whatever errors it had, as one run did.
            var reached = false
            if (sem->sc.phase as u8) >= (SemaPhase::Typed as u8) {
                var _ts = TimeRegion("Sema")
                reached = sem->run_to(SemaPhase::Checked)
            }

            // An import's errors poison what it exports (an alias that never
            // resolved), and this TU's nodes over them stay unlowered, so the
            // lowerings ICE on them. Kept out as for its own errors; codegen
            // skips such a TU by the same walk.
            if reached {
                var me: [u32]
                me.push(ctx->fid)
                reached = self._errored_import(me) == u32::MAX
            }

            if print_sema {
                SemaDump(&sem->sc, sema_opts).run()
            }

            if self._ci->invocation()->frontend.print_unchecked_assumptions {
                self._print_unchecked(&sem->sc)
            }

            if self._ci->invocation()->frontend.print_unsafe != PrintUnsafe::Off
                && sem->sc.tu != &null {
                self._ci->unsafe_uses.settle(unwrap!(sem->sc.tu))
            }

            // The same pin, for incremental Sema's facts: an interface is
            // what the CHECKED tree says, and the lowerings below rewrite it
            // (Compiler/Spec/IncrementalSema.md).
            var has_facts       = false
            var facts_at: usize = 0
            if sem->sc.opts.log_deps && sem->sc.tu != &null {
                var _ti   = TimeRegion("IncrFacts")
                var facts = FileFacts{}
                IncrFacts(&sem->sc, unwrap!(self._ci->pp())->get_symbol_table()).run(
                    &facts,
                )

                facts_at  = self._put_facts(ctx->fid, facts)
                has_facts = true
            }

            // The same pin, for a tool: kals indexes the tree here, before a
            // lowering replaces the operator and literal nodes a user wrote.
            // Whatever the TU reached, including one that stopped early: an
            // editor wants the half-resolved tree of a broken file too.
            var unsafe *observer = self._ci->invocation()->frontend.sema_observer
            if observer != &null {
                unsafe {
                    (observer as unsafe *SemaObserver)->on_checked(&sem->sc)
                }
            }

            // Two continuations instead of one run(), only so the timing tree can
            // tell lowering from mono. run_to is re-entrant and _done() is pure,
            // so stopping at Lowered and resuming is the same schedule.
            if reached {
                {
                    var _tl = TimeRegion("Lower")
                    sem->run_to(SemaPhase::Lowered)
                }

                {
                    var _tm = TimeRegion("Mono")
                    sem->run()
                }
            }

            // The tool's second look, once the lowerings have written what
            // a layout query reads (kals: an ADT's size on hover). Always,
            // so a tool that held something back at on_checked gets it back.
            // A TU whose errors kept the lowerings out has its enums laid
            // out alone, since a file being edited is mostly one of those.
            if observer != &null {
                if !reached {
                    sem->lay_out_adts_for_tool()
                }

                unsafe {
                    (observer as unsafe *SemaObserver)->on_lowered(&sem->sc)
                }
            }

            // Test hook (Tests/cli/driver/ice_flushes_diagnostics.k): an ICE at
            // the worst point for the diagnostics: Sema done on a TU that
            // reported errors, its sink not yet drained, so the test proves
            // the ICE path flushes them.
            if getenv(r"KAIRO_DEBUG_FORCE_ICE") != &null && ctx->diag_sink.error_count() > 0 {
                kairo::std::ice_fail(
                    "forced by KAIRO_DEBUG_FORCE_ICE (a test hook)",
                )
            }

            if ctx->diag_sink.error_count() > 0 {
                ctx->sema_errored = true
                self._clean_closure.clear()
            }

            // Incremental Sema keeps a TU's diagnostics with its record
            // (Compiler/Spec/IncrementalSema.md, change 4 as far as a record
            // needs it): the text this drain delivers, and the other files
            // it names a position in. Only for a recording run; the lowerings
            // and mono above have reported what they will by now.
            var rec_diag       = has_facts && self._ci->incr.on
            var d0:      usize = 0
            if rec_diag {
                var named: [u32]
                ctx->diag_sink.named_fids(ctx->sm, &named)
                var *ff = &self._incr[facts_at]
                for var ni: usize = 0; ni < named.size(); ++ni {
                    if named[ni] != ctx->fid {
                        ff->diag_files.push(ctx->sm->get_filename(named[ni]))
                    }
                }

                ff->diag_files.sort()

                d0 = self._ci->incr_diag_count()
            }

            // A tool keeping diagnostics per file is told whose these are.
            var unsafe *fdc = unsafe (self._ci->invocation()->frontend.file_diags as unsafe *FileDiagConsumer)
            if fdc != &null {
                fdc->enter(ctx->sm->get_filename(ctx->fid))
            }

            ctx->diag_sink.drain_into(self._ci->diag(), ctx->sm)
            if fdc != &null {
                fdc->current = ""
            }

            if rec_diag {
                self._incr[facts_at].diag = self._ci->incr_diag_text(
                    d0,
                    self._ci->incr_diag_count(),
                )
            }

            // Kept past `sem`: the batch rejects two scripts in one link.
            if sem->sc.script_at.is_valid() {
                self.result.script_at = sem->sc.script_at
            }

            if sem->sc.main_at.is_valid() {
                self.result.main_at = sem->sc.main_at
            }

            // Likewise two global allocators. One action compiles every module
            // its input imports, so the second may be in this same loop: that
            // one is reported here, the batch compares actions.
            if sem->sc.tu != &null && unwrap!(sem->sc.tu)->global_alloc_at.is_valid() {
                var here  = unwrap!(sem->sc.tu)->global_alloc_at
                var hfile = ctx->sm->get_filename(here.start)
                // Its forwarders would be strong kairo_global_* definitions in an
                // object that inlined System for its own allocations: refused
                // here rather than at the link. Only a split build gets here
                // (_settle_global_allocator found it otherwise).
                if !self._ci->invocation()->pp.global_allocator_set
                    && !self._ci->invocation()->frontend.stops_before_codegen() {
                    var hname = Path(hfile).filename()
                    var mac   = LowerTargets::global_alloc_set_macro()
                    var d = self._ci->diag()->report(
                        DiagID::SC140E,
                        here.start,
                        f"'{hname}' sets the global allocator, but this build does not define {mac}; pass --global-allocator-set when compiling the program's files separately",
                    )

                    d.first(here)
                    d.emit()
                }

                if !self.result.global_alloc_at.is_valid() {
                    self.result.global_alloc_at   = here
                    self.result.global_alloc_file = hfile.copy()
                } else if self.result.global_alloc_file != hfile {
                    var first = self.result.global_alloc_at
                    var a     = Path(self.result.global_alloc_file).filename()
                    var b     = Path(hfile).filename()
                    var d = self._ci->diag()->report(
                        DiagID::SC138E,
                        here.start,
                        f"two files set the global allocator: '{b}' and '{a}'; a program has one",
                    )

                    d.first(here)
                    d.note(
                        DiagCode(DiagID::SC138N),
                        first.start,
                        f"'{a}' sets it here",
                    )->child_first(first)

                    d.emit()
                }
            }

            // Dump INSIDE the loop: SemaDump reads sc.phase / sc.well_known, which
            // live on this fid's SemaContext and die with the arena.
            if print_lowered {
                io::println(f"-- lowered: {self.path.full_path()} --")
                SemaDump(&sem->sc, sema_opts).run()
            }
        }
    }

    /// How many threads run Sema: the pool, unless --sema-threads
    /// names a count (1 is the one-thread loop, the A/B baseline for the
    /// byte-identical gate). The dumps that print as each TU finishes keep one
    /// thread, as --print-cg does for codegen; so does a one-thread pool.
    priv fn _sema_workers(self) -> usize {
        var *pool = self._ci->pool()
        if is_null_addr(pool) {
            return 1
        }

        var workers = pool->get_thread_count()
        var *fe     = &self._ci->invocation()->frontend
        if fe->sema_threads > 0 {
            workers = (fe->sema_threads as usize)
        }

        if fe->sema_order_seed != 0 && workers < 2 {
            workers = 2 // _reorder acts in the parallel driver
        }

        if fe->print_sema || fe->print_lowered {
            workers = 1
        }

        return workers
    }

    /// Sema over the import groups with each group's front (I, E, V, N, T and
    /// the typed checks before ConformanceChecking, about 85% of Sema's time;
    /// an import cycle's members in lockstep) on the pool, and the rest on
    /// this thread, one group at a time in import order, exactly as the
    /// one-thread loop runs it.
    ///
    /// A front may start once every group it imports has finished all of its
    /// Sema (its importers read its lowered, mono'd tree). It runs beside other
    /// fronts and beside the driver's late part of an earlier group, neither of
    /// which it imports. What keeps every observable order that of the
    /// one-thread loop (Compiler/Spec/Performance.md#parallel-sema):
    ///  - diagnostics go into each TU's own sink and are drained here, in
    ///    group order (_sema_finish);
    ///  - InstantiationRegistry keys its worklist and its homes by the step of
    ///    the one-thread schedule that asked (sema_mint_rank, sema_sub), not by
    ///    the thread that got there first; NullableTypeLowering, the panic-set
    ///    anchor and re-filled foreign shells follow the same keys;
    ///  - Conformance, which decides where an instance diagnostic lands, the
    ///    panic-set barrier, the late checks, the lowerings and mono stay on
    ///    this thread, in order;
    ///  - a once-per-build report T meets in a front (SC157E / SC158E) is
    ///    recorded, not claimed, and the front stops after T; this thread
    ///    claims it at the group's turn (_settle_once), so the first file in
    ///    the one-thread order reports it and stops, as with one thread;
    ///  - a group whose Sema writes facts that TUs not importing it read runs
    ///    alone (a barrier, no front): a builtin TU (lang items,
    ///    WellKnownDecls), a TU declaring a specialization (the registry's
    ///    tables match every use) or an extension (every TU's member lookup
    ///    indexes it). A front that meets such a fact mid-way (an `eval if`
    ///    deferred to layouts, an out-of-line definition of another file's
    ///    member) stops there, and the driver finishes that group alone.
    priv fn _sema_parallel(self,
                           groups:        *ImportGroups,
                           effects:       *EffectTable,
                           rank_base:     u64,
                           print_sema:    bool,
                           print_lowered: bool,
                           sema_opts:     PrintOptions,
                           early_release: bool,
                           set_owners:    *llvm::DenseMap<u64, u64>) {
        var m = groups->starts.size() - 1
        // fid -> group, for the edges.
        var group_of = llvm::DenseMap<u64, u64>()
        for var g: usize = 0; g < m; ++g {
            for var k: usize = (groups->starts[g]); k < (groups->starts[g + 1]); ++k {
                group_of[groups->fids[k] as u64] = (g as u64)
            }
        }

        var slots:   [*SemaSlot]
        var maxdep:  [usize]     ///< 1 + the last group it imports; 0 for none.
        var barrier: [u8]
        for var g: usize = 0; g < m; ++g {
            var *slot = @create SemaSlot()
            slot->rank = group_rank(rank_base, g as u64)
            for var k: usize = (groups->starts[g]); k < (groups->starts[g + 1]); ++k {
                slot->members.push(groups->fids[k])
            }

            var dep:       usize = 0
            var kairo_tus: usize = 0
            var serial           = false
            for var fid: u32 in slot->members {
                var *ctx? = self._global_scope->get_context(fid)
                if ctx == &null {
                    continue
                }

                var *tu? = ctx->tu
                if tu == &null || tu->is_foreign {
                    continue
                }

                kairo_tus += 1
                if self._global_scope->is_builtin_fid(fid)
                    || _declares_specs(tu)
                    || _eval_ifs_declare_specs(tu) {
                    serial = true
                } else {
                    tu->no_extensions = true
                } // _declares_specs is false on any extension.

                for var j: usize = 0; j < tu->import_edges.size(); ++j {
                    var *e = tu->import_edges.get(j)
                    if is_null_addr(e) {
                        continue
                    }

                    var it = group_of.find(e->target_fid as u64)
                    if it == group_of.end() {
                        continue
                    }

                    var h = (it->second as usize)
                    if h != g && h + 1 > dep {
                        dep = h + 1
                    }
                }
            }

            slot->front = kairo_tus >= 1 && !serial
            slots.push(slot)
            maxdep.push(dep)
            barrier.push(
                if (kairo_tus > 0 && serial) => (1 as u8) else => (0 as u8),
            )
        }

        var order = self._ci->invocation()->frontend.sema_order_seed as u64

        var unsafe *rec                = TimeReport::current()
        var        next_barrier: usize = 0
        for var r: usize = 0; r < m; ++r {
            // Groups r.. whose imports are all finished, up to the next barrier.
            while next_barrier < m && (next_barrier < r || barrier[next_barrier] == 0) {
                next_barrier += 1
            }

            var ready: [usize]
            for var h: usize = r; h < m && h < next_barrier; ++h {
                if !slots[h]->queued && slots[h]->front && maxdep[h] <= r {
                    ready.push(h)
                }
            }

            if order != 0 {
                ready = Self::_reorder(ready, r, &order)
            }

            for var h: usize in ready {
                var *sh = slots[h]
                // Constructing a Sema can mint (lang records), so it counts as
                // the group's own requests, as it does in the one-thread loop.
                sh->enter()
                sh->sems = self._sema_make(sh->members)
                SemaSlot::leave()
                sh->queued = true
                if sh->sems.size() == 0 {
                    sh->front = false
                    continue
                }

                if h == r { // the driver runs it just below.
                    continue
                }

                self._ci->pool()->enqueue(
                    kairo::SmallFunction<64>(
                        fn () |sh, rec| {
                            var _kt = TimeReport::Worker(rec)
                            sh->run_front()
                        },
                    ),
                    SEMA_GROUP,
                )
            }

            var *slot = slots[r]
            if !slot->queued {
                slot->enter()
                slot->sems = self._sema_make(slot->members)
                SemaSlot::leave()
                slot->queued = true
            }

            if slot->front {
                slot->run_front() // a no-op when a worker has it
                while !slot->done.load(cxx::std::memory_order_acquire) { // park, not yield
                    slot->done.wait(false, cxx::std::memory_order_acquire)
                }
            }

            // A barrier group, and a TU whose front stopped early, run the
            // stages that write what other TUs' fronts read (the registry's
            // specializations, the extension index, lang items, another file's
            // redeclaration rings): alone, once every front in flight is done.
            // Any other group's late part runs beside the fronts of later
            // groups, which never import it and read none of what it writes
            // (Compiler/Spec/Performance.md#parallel-sema).
            var alone = barrier[r] != 0 || slot->partial
            for var h: usize = r + 1; alone && h < m; ++h {
                var *sh = slots[h]
                if !(sh->queued && sh->front) {
                    continue
                }

                while !sh->done.load(cxx::std::memory_order_acquire) {
                    sh->done.wait(false, cxx::std::memory_order_acquire)
                }
            }

            slot->enter()
            self._settle_once(slot)
            self._sema_finish(
                slot->sems,
                effects,
                print_sema,
                print_lowered,
                sema_opts,
            )

            SemaSlot::leave()
            if slot->members.size() > 0 && progress_on() {
                progress_tick(
                    PROGRESS_SEMA,
                    self._ci->sm()->get_filename(slot->members[0]),
                    slot->members.size(),
                )
            }

            for var i: usize = 0; i < slot->sems.size(); ++i {
                if slot->sems[i] != &null {
                    @destroy unsafe (slot->sems[i] as *Sema)
                }
            }

            slot->sems.clear()
            if early_release {
                self._release_group_sets(slot->members, set_owners)
            }
        }

        self._ci->pool()->wait_group(SEMA_GROUP)
        for var g: usize = 0; g < m; ++g {
            if !is_null_addr(slots[g]) {
                @destroy slots[g]
            }
        }
    }

    /// Another order in which the driver may hand out the fronts in `ready` at
    /// turn `r`, chosen by `seed` (--sema-order-seed), which it moves on: `r`
    /// itself and about half of the others, shuffled. One left out is ready
    /// again at the next turn. Every such order gives the same output, and with
    /// one thread each front runs whole as it is handed out, so an order that
    /// does not can be run again
    priv static fn _reorder(const ready: [usize], r: usize, seed: *u64) -> [usize] {
        var out: [usize]
        for var h: usize in ready {
            *seed = canon_mix(*seed)
            if h == r || (*seed & 1) != 0 {
                out.insert(((*seed >> 1) % (out.size() as u64 + 1)) as usize, h)
            }
        }

        return out
    }

    /// The group's turn for the once-per-build reports its front deferred
    /// (SemaContext::once_log): each is claimed now, in the order the front
    /// met them, as T claims on this thread, so the file that reports it is
    /// the first in the one-thread order whatever the fronts' timing. Every
    /// earlier group has finished, and with it every claim a one-thread run
    /// makes before this group's. A claimed report is a T error, and stops
    /// its TU after T as T's own gate would have (Sema::stop_if_types_errored).
    priv fn _settle_once(self, slot: *SemaSlot) {
        for var i: usize = 0; i < slot->sems.size(); ++i {
            slot->sems[i]->sc.once_log = &null
        }

        for var i: usize = 0; i < slot->once.size(); ++i {
            var *m = &slot->once[i]
            TypeResolution(m->sc).report_selection(unwrap!(m->entry), m->at)
        }

        if slot->once.size() == 0 {
            return
        }

        slot->once.clear()
        for var i: usize = 0; i < slot->sems.size(); ++i {
            slot->sems[i]->stop_if_types_errored()
        }
    }

    /// Give back a finished group's hold on its TUs' header sets; the last
    /// owner's release frees a set that contributed nothing (see _sema).
    /// --print-unchecked-assumptions: one line per assumption of `sc`'s TU,
    /// `file:line:col: unchecked assumption: text`, at the call it is about.
    priv fn _print_unchecked(self, sc: *SemaContext) {
        var *sm = self._ci->sm()
        for var i: usize = 0; i < sc->unchecked.size(); ++i {
            var *u = &sc->unchecked[i]
            if !u->at.is_valid() {
                io::println(f"<unknown>: unchecked assumption: {u->text}")
                continue
            }

            var lc = sm->reported(u->at.start)
            io::println(
                f"{lc.path}:{lc.line}:{lc.column}: unchecked assumption: {u->text}",
            )
        }
    }

    priv fn _release_group_sets(self, const members: [u32], set_owners: *llvm::DenseMap<u64, u64>) {
        for var fid: u32 in members {
            var *mctx? = self._global_scope->get_context(fid)
            if mctx == &null {
                continue
            }

            var *mtu? = mctx->tu
            if mtu == &null || mtu->header_set == &null {
                continue
            }

            var key = (mtu->header_set as usize as u64)
            var it  = set_owners->find(key)
            if it == set_owners->end() || it->second == 0 {
                continue
            }

            it->second -= 1
            if it->second == 0 {
                (unsafe (mtu->header_set as unsafe *HeaderSet))->release_unused()
            }
        }
    }

    /// The fids an inputs-only run (LinkerOptions::inputs_only) emits for
    /// this action: its own file, and under --print-ir-imports-only the
    /// files that file imports as written (not the implicit prelude, not
    /// ffi headers). Empty for a discovered file, which emits nothing.
    priv fn _emit_scope_fids(self) -> [u32] {
        var out: [u32]
        if self.discovered {
            return out
        }

        out.push(self._file_id)
        if !self._ci->invocation()->linker.emits_direct_imports() {
            return out
        }

        var *ctx? = self._global_scope->get_context(self._file_id)
        if ctx == &null || ctx->tu == &null {
            return out
        }

        var *tu = unwrap!(ctx->tu)
        for var j: usize = 0; j < tu->import_edges.size(); ++j {
            var *e = tu->import_edges.get(j)
            if is_null_addr(e) || e->target_fid == u32::MAX || e->target_fid == 0 {
                continue
            }

            var *d? = e->decl
            if d != &null && d->is_prelude {
                continue
            }

            if !(e->target_fid in out) {
                out.push(e->target_fid)
            }
        }

        return out
    }

    /// --print-ir prints TU `fid`: FrontendOptions::prints_ir_of on its
    /// print name, <library's directory>/<path> under a library root
    /// (builtin/<path>, std/<path>), else relative to the working
    /// directory, else absolute.
    priv fn _prints_ir_of(self, fid: u32) -> bool {
        var *fe = &self._ci->invocation()->frontend
        if fe->print_ir_include.size() == 0 && fe->print_ir_exclude.size() == 0 {
            return fe->print_ir
        }

        var file = Path(self._ci->sm()->get_filename(fid))
        var abs  = file.full_path()
        var name = ""
        for var row: usize = 0; row < library_roots()->size() && name.is_empty(); ++row {
            var root = ResourceLayout::root_of(self._ci->invocation(), row)
            var rel = if (root.is_empty()) => ("") else => file.relative_to(Path(root))
            if !rel.is_empty() {
                name = (*library_roots())[row].subdir.copy() + "/" + rel
            }
        }

        if name.is_empty() {
            name = file.relative_to(Path::cwd())
            if name.is_empty() {
                name = abs.copy()
            }
        }

        return fe->prints_ir_of(name, abs)
    }

    // The first TU reachable from `roots` through the import edges that Sema
    // reported errors against, or u32::MAX. Every emitter's gate: an errored
    // TU's decls are poisoned or never lowered, and so is what it exports to
    // an importer. Walked through the import edges, not _fids: that holds
    // only the fids THIS action claimed, and a TU an earlier input already
    // analysed (and reported) is one this graph imports but does not own.
    priv fn _errored_import(self, const roots: [u32]) -> u32 {
        var seen          = llvm::DenseSet<u64>()
        var stack:  [u32]
        var walked: [u32]
        for var fid: u32 in roots {
            if self._clean_closure.contains(fid as u64) || seen.contains(fid as u64) {
                continue
            }

            stack.push(fid)
            seen.insert(fid as u64)
        }

        while stack.size() > 0 {
            var fid = stack.remove(stack.size() - 1)
            walked.push(fid)
            var *ectx? = self._global_scope->get_context(fid)
            if ectx == &null {
                continue
            }

            if ectx->sema_errored {
                return fid
            }

            var *etu? = ectx->tu
            if etu == &null {
                continue
            }

            for var j: usize = 0; j < etu->import_edges.size(); ++j {
                var *e = etu->import_edges.get(j)
                if is_null_addr(e) {
                    continue
                }

                var t = e->target_fid
                if t == u32::MAX {
                    continue
                }

                if seen.contains(t as u64) || self._clean_closure.contains(t as u64) {
                    continue
                }

                seen.insert(t as u64)
                stack.push(t)
            }
        }

        // no error anywhere below: each walked fid's closure lies inside this walk
        for var fid: u32 in walked {
            self._clean_closure.insert(fid as u64)
        }

        return u32::MAX
    }

    priv fn _codegen(self) -> bool {
        var _t = TimeRegion("Codegen")

        self._stage = TUStage::Codegen

        {
            var _tw = TimeRegion("ClangStartupWait")
            self._ci->pool()->wait_group(CLANG_STARTUP_GROUP)
        }

        // A TU Sema reported errors against is emitted by nobody, and neither is
        // anything that imports it: its decls are poisoned or were never lowered
        // (a field initializer FieldInitLowering skipped), and the emitters'
        // guards would ICE and abort the batch, hiding every other diagnostic.
        // Its errors are already in the engine, so the batch fails on those.
        var bad = self._errored_import(self._fids)
        if bad != u32::MAX {
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"codegen: skipped, {self._ci->sm()->get_filename(bad)} had errors",
            )

            self._stage = TUStage::Failed
            return false
        }

        var *be? = self._ci->backend()
        if be == &null || !be->ready() {
            return self._fatal(DiagID::I006F, "clang backend not ready")
        }

        var *fe    = &self._ci->invocation()->frontend
        var *psym  = unwrap!(self._ci->pp())->get_symbol_table()
        var *insts = self._global_scope->instances()
        // Sema is done minting for this action and nothing below writes the
        // registry, so codegen's plans and workers read it lock-free until
        // here returns; the next action's Sema writes it again. Every pool
        // task below is waited for before any return.
        insts->freeze()
        finally {
            insts->thaw()
        }

        // One object per Kairo TU with something to define. Foreign fids are C++
        // headers: clang parsed them, nothing is emitted for them.
        var own:      [u32]
        var n               = self._fids.size()
        var any_kairo       = false
        // --emit-scope=inputs: this action's own file only, and nothing for a
        // discovered one (a header to this run). The rest is analysed for it.
        var inputs_only       = self._ci->invocation()->linker.inputs_only()
        var scope             = self._emit_scope_fids()
        var cand:       [u32]
        for var i: usize = 0; i < n; ++i {
            var f = self._fids[n - 1 - i] // reverse tree order: imports before importers.
            if self._ci->is_foreign_fid(f) {
                continue
            }

            any_kairo = true
            if inputs_only && !(f in scope) {
                continue
            }

            cand.push(f)
        }

        // An empty TU (zero bytes, comments, only `pub import`s) has done
        // all it can (it resolved as an import, it passed sema). Decided on
        // the PLAN, before any backend or anchor exists for it, so it gets no
        // CodegenBackend, no clang run and no object.
        //
        // A plan's one in-place write that other plans read is the entry TU's
        // cxx_escaping (prepare_shared); made first, serially and in this order,
        // the plans are then read-only and run side by side, as the codegen
        // workers run them. Run serially, one plan per TU on this thread,
        // they took seconds on a large graph. Verdicts are read back in order.
        {
            var *psym0 = unwrap!(self._ci->pp())->get_symbol_table()
            var *inst0 = self._global_scope->instances()
            for var f: u32 in cand {
                var *sctx? = self._global_scope->get_context(f)
                if sctx == &null || sctx->tu == &null {
                    continue
                }

                var scg   = CodegenContext(sctx, &null, psym0, inst0)
                var sprep = EmitPlan(&scg, PlanMode::Header)
                sprep.prepare_shared()
            }
        }

        var empty: [u8]
        for var i: usize = 0; i < cand.size(); ++i {
            empty.push(0 as u8)
        }

        {
            var e_p: unsafe *u8        = &null
            var c_p: unsafe *const u32 = &null
            if cand.size() > 0 {
                e_p = unsafe (unwrap!(empty.c_ptr_mutable()) as unsafe *u8)
                c_p = unsafe (unwrap!(cand.data()) as unsafe *const u32)
            }

            var *me = &self
            for var i: usize = 0; i < cand.size(); ++i {
                self._ci->pool()->enqueue(
                    kairo::SmallFunction<64>(
                        fn () |e_p, c_p, me, i| {
                            if me->_tu_is_empty(c_p[i]) {
                                e_p[i] = (1)
                            }
                        },
                    ),
                    14,
                ) // the emptiness plans.
            }

            self._ci->pool()->wait_group(14)
        }

        for var i: usize = 0; i < cand.size(); ++i {
            var f = cand[i]
            if empty[i] != (0 as u8) {
                kairo::Logger::info(
                    kairo::Logger::Stage::Driver,
                    f"nothing to define in {self._ci->sm()->get_filename(f)}; no object",
                )

                continue
            }

            own.push(f)
        }

        if !any_kairo {
            return self._fatal(
                DiagID::I006F,
                "codegen: no Kairo translation unit to emit",
            )
        }

        // -o under -c names the one object; a graph emits several, and they go
        // to --cache-dir. A linking run never has a single object here: -o is
        // the executable then.
        // What each TU writes (--emit), all under the object dir, one
        // ExecuteAction each. The extension is the kind's.
        var kinds: [EmitKind]
        var exts:  [string]
        if fe->emit_obj {
            kinds.push(EmitKind::Obj)
            exts.push(".o")
        }

        if fe->emit_asm {
            kinds.push(EmitKind::Asm)
            exts.push(".s")
        }

        if fe->emit_llvm_ir {
            kinds.push(EmitKind::LLVMIR)
            exts.push(".ll")
        }

        if fe->emit_llvm_bc {
            kinds.push(EmitKind::LLVMBC)
            exts.push(".bc")
        }

        if kinds.size() == 0 {
            return self._fatal(DiagID::I961F, "--emit names no output to write")
        }

        // -o names the one USER translation unit's output. The prelude (builtin,
        // std) and any imported module are separate TUs in `own` too, but they are
        // not what -o is about: they go under the object dir. So the I959F count
        // is user inputs and kinds, never `own`, which always holds the prelude.
        var single_obj = self._ci->single_object()
        if !single_obj.is_empty() {
            var n_out = self._ci->kairo_input_count() * kinds.size()
            if n_out > 1 {
                return self._fatal(
                    DiagID::I959F,
                    f"-o {single_obj} names one output, but this build emits {n_out}; use --cache-dir <dir> for them",
                )
            }
        }

        var obj_dir = self._ci->work_dir()

        // Every TU loads the same headers: the whole graph's sets, in graph
        // order, as one PCH (CodegenPCH). Normally already built on the pool
        // during Sema (prebuild_codegen_pch); else built here, before the first
        // TU.
        var graph_sets              = self._graph_header_sets()
        var merged:    *CodegenPCH? = null
        // Also for ONE set: the sets write no PCH of their own now.
        if graph_sets.size() > 0 && self._ci->headers() != &null {
            unwrap!(self._ci->headers())->wait_all()
            {
                var _tw = TimeRegion("CodegenPCHWait")
                unwrap!(self._ci->headers())->wait_codegen_pch()
            }

            merged = unwrap!(self._ci->headers())->codegen_pch(graph_sets, "")
        }

        // Pre-pass, driver thread: every decision about a TU (its output paths,
        // its header sets), so the per-TU compile below reads nothing it shares
        // with another TU except what is read-only from here on.
        var crun = CodegenRun()
        crun.be        = be
        crun.psym      = psym
        crun.instances = insts
        crun.merged    = merged
        // Each level a line object or keyed companion compiles at, with its
        // PCH (prebuilt beside `merged`).
        for var w in self._graph_line_words() {
            crun.line_words.push(w.copy())
            var p: *CodegenPCH? = null
            if graph_sets.size() > 0 && self._ci->headers() != &null {
                p = unwrap!(self._ci->headers())->codegen_pch(graph_sets, w)
            }

            crun.line_pchs.push(p)
        }

        var jobs: [*CodegenJob]
        var all_sets             = llvm::SmallVector<unsafe *HeaderSet, 2>()
        var used_stems: [string]
        for var fid: u32 in own {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null {
                for var j: *CodegenJob? in jobs {
                    if j != &null {
                        @destroy j
                    }
                }

                return self._fatal(
                    DiagID::I006F,
                    "codegen: no ASTContext for a Kairo fid",
                )
            }

            var ksize = (self._ci->sm()->get_file_size(fid) as u32)

            // The output path mirrors the module path, so two modules of the
            // same leaf name do not collide. A pathless TU (outside every search
            // dir) is named by its file stem instead.
            var stem     = ""
            var obj_stem = "" // the object dir's name for it, whatever `stem` became
            var to_single = !single_obj.is_empty() && fid == self._file_id && !self.discovered
            if !to_single {
                var ocg  = CodegenContext(ctx, &null, psym, insts)
                var sp   = Speller(&ocg)
                var segs = sp.module_segments(ctx->tu)
                var rel  = ""
                for var i: usize = 0; i < segs.size(); ++i {
                    if i > 0 {
                        rel += "/"
                    }

                    rel += segs[i]
                }

                // A one-segment path sits beside a C/C++ input's <stem>.o, and
                // `foo.cc` including `foo.k` is the common case: kairo_object_stem
                // moves the Kairo object aside, as it did when foo.k was an entry.
                var pin = pin_stem(ctx->tu)
                if !pin.is_empty() {
                    // Other files may pin the path: named as its header is.
                    rel += "." + pin + ".k"
                } else if rel.size() == 0 {
                    rel = self._ci->kairo_object_stem(self.path.stem())
                } else if segs.size() == 1 {
                    rel = self._ci->kairo_object_stem(rel.copy())
                }

                // A run that leaves only the command line's own objects
                // (CompilerInstance::spill_dir) writes the others elsewhere.
                var tu_dir = obj_dir.copy()
                if !self._ci->keeps_object_of(self._ci->sm()->get_filename(fid)) {
                    tu_dir = self._ci->spill_dir()
                }

                stem     = tu_dir + "/" + rel
                obj_stem = stem.copy()
                // Two TUs can map to one object name: a pathless `builtin.k`
                // outside every search dir is named by its stem, as the builtin
                // root is. Serially the later TU overwrote the earlier and the
                // link happened to keep the right one; side by side, which write
                // lands last is a race. The later TU in graph order (the
                // importer) takes a fid-suffixed name.
                var taken = false
                for *p in used_stems {
                    if *p == obj_stem {
                        taken = true
                        break
                    }
                }

                if taken {
                    obj_stem = obj_stem + f"-{fid}"
                    stem     = obj_stem.copy()
                }

                used_stems.push(obj_stem.copy())
                var beside = if (self.discovered || fid != self._file_id) => ("")
                             else => self._ci->emit_beside(self.path.stem())
                if !beside.is_empty() {
                    stem = beside.copy()
                }
            }

            var *job = @create CodegenJob()
            job->fid   = fid
            job->ctx   = ctx
            job->ksize = ksize
            job->path  = self._ci->sm()->get_filename(fid)
            if fe->print_cg {
                job->print |= 2
            }

            if fe->print_ir && self._prints_ir_of(fid) {
                job->print |= 1
            }

            for var k: usize = 0; k < kinds.size(); ++k {
                var out = if (to_single) => (single_obj.copy()) else => stem.copy() + exts[k]
                // An object nobody listed is a link input only.
                if !to_single && kinds[k] == EmitKind::Obj && !self._ci->obj_listed() {
                    out = obj_stem.copy() + exts[k]
                }

                self._ensure_parent_dir(out)
                if k == 0 && self._ci->asks_make_rule() {
                    self._ci->main_outputs[fid] = self._ci->final_path(out)
                }

                job->kinds.push(kinds[k])
                job->outs.push(out)
            }

            // Phase B loads phase A's PCHs instead of re-parsing the headers:
            // the merged one when it built, else one per set (CodegenBackend::
            // run), where only the first loads as a PCH and the rest are text.
            var sets:    [unsafe *HeaderSet]
            var *own_tu?                     = ctx->tu
            if own_tu != &null && own_tu->header_set != &null {
                sets.push(unsafe (own_tu->header_set as unsafe *HeaderSet))
            }

            // The whole graph's: an inline body this TU emits may name a header
            // of a module an earlier input claimed (builtin's rt/fmt.h).
            for var hs: unsafe *HeaderSet in graph_sets {
                var dup = false
                for var j: usize = 0; j < sets.size(); ++j {
                    if sets[j] == hs {
                        dup = true
                        break
                    }
                }

                if !dup {
                    sets.push(hs)
                }
            }

            // Per-set fallback: the set that is costliest to re-parse goes first,
            // as the PCH. Headers are include-guarded and each set stands alone,
            // so only which one loads as the PCH changes, not what is declared.
            // Without this a builtin TU loaded its small rt/fmt.h set and parsed
            // libc++'s <coroutine> as text, every TU (4.7x on a small program).
            var big: usize = 0
            for var j: usize = 1; j < sets.size(); ++j {
                if !sets[j]->ok {
                    continue
                }

                if !sets[big]->ok || sets[j]->files.size() > sets[big]->files.size() {
                    big = j
                }
            }

            if big > 0 {
                var unsafe *b = sets[big]
                sets.remove(big as usize)
                sets.insert(0, b)
            }

            for var hs: unsafe *HeaderSet in sets {
                var dup = false
                for var j: usize = 0; j < all_sets.size(); ++j {
                    if all_sets[j] == hs {
                        dup = true
                        break
                    }
                }

                if !dup {
                    all_sets.push_back(hs)
                }
            }

            job->sets = sets
            if ctx->tu != &null && !unwrap!(ctx->tu)->file_target.is_empty() {
                self._line_job(job, unwrap!(be))
            }

            jobs.push(job)

            // The one cache a plan fills in place that other TUs' plans read
            // (EmitPlan::prepare_shared): filled here, one TU at a time, so the
            // fills below only read what they share.
            var pcg  = CodegenContext(ctx, &null, psym, insts)
            var prep = EmitPlan(&pcg, PlanMode::Header)
            prep.prepare_shared()
        }

        // Everything any TU's VFS will hold, mounted (well, listed) before the
        // first TU starts: nothing is added once workers read.
        crun.mount(
            Slice<const unsafe *HeaderSet>(all_sets.data(), all_sets.size()),
        )

        // The graph-independent facts every plan below reads (EmitPlan::
        // set_file_ranks, assign_homes; Compiler/Spec/Incremental.md#shared-across-graphs):
        // a TU's stream, and so its object, must be the same in every graph
        // that holds it, or kairo, kcc and kfmt could not share one cache.
        // Always, cache or not: a reused object is what a clean compile writes.
        var jkeys:  [string]
        var gmods:  [u32]
        var gedges: [[u32]]
        finally {
            EmitPlan::reset_graph_facts()
        }

        {
            var _tg             = TimeRegion("GraphFacts")
            var rkeys: [string]
            var rfids: [u32]
            for var gf: u32 in self._graph {
                var *gctx? = self._global_scope->get_context(gf)
                if gctx == &null || gctx->tu == &null {
                    continue
                }

                var gcg = CodegenContext(gctx, &null, psym, insts)
                var gsp = Speller(&gcg)
                rkeys.push(
                    "0" + self._module_key(
                        &gsp,
                        gctx->tu,
                        self._ci->sm()->get_filename(gf),
                    ),
                )

                rfids.push(gf)
            }

            // Headers (a foreign declaration's file) after every module, by path.
            for var hs: unsafe *HeaderSet in graph_sets {
                for var i: usize = 0; i < hs->files.size(); ++i {
                    if hs->files[i].kfid == 0 {
                        continue
                    }

                    rkeys.push("1" + hs->files[i].path)
                    rfids.push(hs->files[i].kfid)
                }
            }

            EmitPlan::set_file_ranks(rkeys, rfids)
            // The import graph: each TU's own file order walks it, and the
            // homes rule reads which user imports which.
            for var gf: u32 in self._graph {
                var *gctx? = self._global_scope->get_context(gf)
                if gctx == &null || gctx->tu == &null || unwrap!(gctx->tu)->is_foreign {
                    continue
                }

                var ts: [u32]
                for var k: usize = 0; k < unwrap!(gctx->tu)->import_edges.size(); ++k {
                    var *e = unwrap!(gctx->tu)->import_edges.get(k)
                    if !is_null_addr(e) && e->target_fid != 0 {
                        ts.push(e->target_fid)
                    }
                }

                gmods.push(gf)
                gedges.push(ts)
            }

            var prelude: u32 = 0
            if !self._ci->invocation()->pp.no_builtins
                && self._ci->invocation()->pp.prelude_path.size() > 0 {
                prelude = self._ci->sm()->load_file(
                    Path(self._ci->invocation()->pp.prelude_path),
                )
            }

            EmitPlan::set_graph(gmods, gedges, prelude)

            var plans: [*EmitPlan]
            for var j: *CodegenJob in jobs {
                var kcg = CodegenContext(j->ctx, &null, psym, insts)
                var ksp = Speller(&kcg)
                jkeys.push(
                    self._module_key(&ksp, j->ctx->tu, Path(j->path).filename()),
                )
            }

            // Each TU's plan, side by side, for the instances it admits. Kept:
            // the homes change only a plan's tier 3, which each TU's next
            // step writes again (CodegenJob::home_plan) before it fills.
            {
                var _tp = TimeRegion("Plans")
                var q   = CodegenQueue()
                q.run  = &crun
                q.step = QueueStep::Plan
                for var j: *CodegenJob in jobs {
                    q.add(j)
                }

                self._enqueue_queue(
                    &q,
                    self._ci->pool()->get_thread_count(),
                    _tp.record(),
                )

                self._ci->pool()->wait_group(CODEGEN_GROUP)
            }

            for var j: *CodegenJob in jobs {
                plans.push(unwrap!(j->plan))
            }

            EmitPlan::assign_homes(plans, jkeys)
        }

        // Which TUs compile under an interface PCH (Compiler/Spec/Codegen.md#the-interface-pch):
        // one per flavour (Speller::interface_flavour), since TUs that spell a
        // declaration differently never share one. Not under --print-cg /
        // --print-ir, which print each TU's whole stream, nor -Wshift-count-
        // unproven, which reports on the own bodies a TU does not write.
        // Decided over EVERY TU, the ones the cache serves included, so an
        // incremental run builds the PCH a clean run would and its objects
        // are the clean run's.
        var iface_mode = self._iface_pch_mode()
        var warn_shift = false
        if jobs.size() > 0 {
            var wcg = CodegenContext(jobs[0]->ctx, &null, psym, insts)
            warn_shift = wcg.opts.warn_unproven_shift
        }

        var flavours: [u8]
        // u8, not bool: vector<bool> hands back bit references.
        var flavour_on: [u8]
        flavour_on.push(0 as u8)
        flavour_on.push(0 as u8)
        flavour_on.push(0 as u8) // LINE_FLAVOUR: never on.
        for var j: *CodegenJob in jobs {
            // A line object compiles at its level, whose PCH is the one it
            // loads; the interface PCH chains on the compile line's.
            if j->line_role != 0 {
                flavours.push(LINE_FLAVOUR)
                continue
            }

            var fcg = CodegenContext(j->ctx, &null, psym, insts)
            var fsp = Speller(&fcg)
            flavours.push(fsp.interface_flavour(j->ctx->tu))
        }

        if iface_mode != 0 && !fe->print_cg && !fe->print_ir && !warn_shift {
            for var flavour: u8 = 0; flavour < 2; ++flavour {
                var count: usize = 0
                var bytes: usize = 0
                for var i: usize = 0; i < jobs.size(); ++i {
                    if flavours[i] != flavour {
                        continue
                    }

                    count += 1
                    bytes += jobs[i]->ksize as usize
                }

                // The library flavour (Speller::interface_flavour) always
                // compiles under its PCH: whether a TU does is in its object
                // key, and a rule that read how much of the library this
                // program imports (hello's 38 TUs against os::linux's 63)
                // would give each library unit another key in every program.
                // The PCH is built only when one of its TUs compiles, so a run
                // that reuses the library never pays for it.
                //
                // The program's own: auto only where it pays. The PCH is one
                // serial parse ahead of the fan-out, and what it saves is each
                // TU re-parsing its imports' interfaces in parallel; on a
                // hello-sized program that parallel re-parse is cheaper than
                // the serial union, on the compiler's own (316 TUs, 10 MB) it
                // is most of codegen.
                var on = count > 0
                if flavour != LIBRARY_FLAVOUR {
                    on = !(count < 2 || iface_mode == 3 && bytes < IFACE_PCH_MIN_BYTES)
                }

                if on {
                    flavour_on[flavour as usize] = (1 as u8)
                }
            }
        }

        for var i: usize = 0; i < jobs.size(); ++i {
            jobs[i]->iface_on = flavour_on[flavours[i] as usize] != (0 as u8)
        }

        // Each flavour's PCH takes its TUs in module-path order (iface_order),
        // and the first one writes the stream helpers every TU shares
        // (InterfaceEmitter's __kairo_fn / __kairo_raw_fn, anchored at that
        // TU's first byte): with -g, every object compiled under the PCH
        // names that TU's file in its debug info, so its key says which
        // (ObjectCache::key's writer). By module path, not graph order, so
        // kairo and kfmt agree on it.
        var iface_order: [usize]
        for var i: usize = 0; i < jobs.size(); ++i {
            iface_order.push(i)
        }

        {
            var *kp = &jkeys
            iface_order.sort_by(
                fn (a: *const usize, b: *const usize) |kp| -> Ordering {
                    if (*kp)[*a] != (*kp)[*b] {
                        return (*kp)[*a] <=> (*kp)[*b]
                    }

                    return *a <=> *b
                },
            )
        }

        // Per flavour: the first TU, usize::MAX for none
        var iface_first: [usize]
        for var fl: usize = 0; fl <= (LINE_FLAVOUR as usize); ++fl {
            iface_first.push(usize::MAX)
        }

        for var oi: usize in iface_order {
            var fl = flavours[oi] as usize
            if iface_first[fl] == usize::MAX {
                iface_first[fl] = oi
            }
        }

        // The PCH's Sema agreement walk also finds calls in bodies whose
        // Kairo file is no TU of it (a library file in the program's PCH, a
        // module with no object of its own such as builtin::base::ops),
        // written there by the TUs whose streams reach that file. Such a
        // finding goes to one carrier per file (walk_carrier: flavour << 32 |
        // file -> job), whose key names the file and every TU that reaches it
        // (walk_text, ObjectCache::key's walk): another set of them can make
        // other findings there. The carrier is the entry where it is a TU of
        // that PCH, its object this program's whatever the key holds; else
        // (the library's PCH) the first TU in module-path order that reaches
        // the file. Every other TU keeps one key whatever else the program
        // holds. Made with the keys; a finding with no carrier is not stored
        // (agree_unkeyed).
        var walk_carrier          = llvm::DenseMap<u64, u32>()
        var walk_text:   [string]
        for var ji: usize = 0; ji < jobs.size(); ++ji {
            walk_text.push("")
        }

        // The incremental object cache, phase 1 (Driver/ObjectCache.k,
        // Compiler/Spec/Incremental.md): each TU's key from the stream its
        // fill would write, then the TUs whose object the cache holds skip
        // codegen and clang. Objects only, one kind: a .s/.ll/.bc is an
        // output the user asked for, and --print-cg / --print-ir print the
        // stream a reused TU would never write.
        progress_begin(PROGRESS_CODEGEN, jobs.size())
        var ocache = ObjectCache()
        // The agreement walk says which TUs hold a place (place_unkeyed):
        // without it, any may
        var no_walk = self._ci->invocation()->codegen.sema_agreement == 0
        var caching = kinds.size() == 1
            && kinds[0] == EmitKind::Obj
            && !fe->print_cg
            && !fe->print_ir
            && !no_cache()
            && ocache.setup(
                be,
                self._ci->object_store_dir(),
                self._ci->invocation()->linker.cache_dir.is_empty(),
                no_walk
                    || FlagTranslator::tu_words_hold_lines(
                        self._ci->invocation()->codegen.cxx_flags,
                    ),
            )

        // The interface PCHs: every TU's declarations and template / inline
        // bodies parsed once, chained on the header PCH, so each TU parses
        // only what its object defines. One per flavour, whose TUs iface_jobs
        // lists. A flavour none of whose TUs compiles this run reads none
        var iface_jobs: [[*CodegenJob]]
        var ifaces:     [*InterfacePCH?]
        for var flavour: u8 = 0; flavour < 2; ++flavour {
            var mine: [*CodegenJob]
            for var i: usize in iface_order {
                if flavours[i] == flavour && jobs[i]->iface_on {
                    mine.push(jobs[i])
                }
            }

            iface_jobs.push(mine)
            ifaces.push(&null)
        }

        finally {
            self._ci->pool()->wait_group(INTERFACE_GROUP)
            for var p: *InterfacePCH? in ifaces {
                if p != &null {
                    var dp: *InterfacePCH = unwrap!(p)
                    @destroy dp
                }
            }
        }

        if caching {
            var _tk = TimeRegion("CacheKeys")
            // Which TUs compile is known once every key is, but a TU whose
            // source changed almost surely does: its flavour's PCH is built
            // beside the keys
            for var flavour: usize = 0; flavour < ifaces.size(); ++flavour {
                for var j: *CodegenJob in iface_jobs[flavour] {
                    // Where an earlier run left it: "" is "written in place"
                    var kept = self._ci->kept_path(j->outs[0])
                    if kept.is_empty() {
                        kept = j->outs[0].copy()
                    }

                    var src = hash_source(self._ci->sm(), j->fid)
                    if fe->force_recompile || ocache.likely_compiles(kept, src) {
                        ifaces[flavour] = self._start_interface(
                            &iface_jobs[flavour],
                            flavour,
                            &crun,
                            _tk.record(),
                        )

                        break
                    }
                }
            }

            // Which header files each TU can reach (ObjectCache::tu_headers):
            // the graph's modules and their import edges.
            var merged_time: [string]
            if merged != &null {
                for *p in merged->time_files {
                    merged_time.push(p->copy())
                }
            }

            ocache.begin_run(
                graph_sets,
                merged != &null && merged->ok,
                merged_time,
                gmods,
                gedges,
            )

            // What the Sema agreement pass does to an object and to the
            // findings stored with it. A run without the walk stores no
            // findings, so a run with it must not take its objects for
            // ones the walk had nothing to say about; a repair changes the
            // object's code; the test hook changes what is found. Whether
            // a run reports or only counts is not here: the findings are
            // stored either way, and the run that reuses the object decides.
            var *cgo = &self._ci->invocation()->codegen
            if cgo->sema_agreement == 0 {
                ocache.run_part += "agree off\n"
            } else if cgo->sema_agreement_repair == 0 {
                ocache.run_part += "agree walk " + sema_agree_checks() + "\n"
            } else {
                ocache.run_part += "agree walk repair " + sema_agree_checks() + "\n"
            }

            if cgo->test_sema_agreement_no_adl {
                ocache.run_part += "agree no-adl\n"
            }

            // A Kairo pass turned off changes the object but no cc1 word:
            // the passes are registered with the pipeline, not spelled.
            for *name in cgo->kairo_pass_off {
                ocache.run_part += "kairo-pass off " + ObjectCache::clean(*name) + "\n"
            }

            if !cgo->test_sema_agreement_swap.is_empty() {
                ocache.run_part += "agree swap " + ObjectCache::clean(
                    cgo->test_sema_agreement_swap,
                ) + "\n"
            }

            {
                var _th = TimeRegion("HashStreams")
                var q   = CodegenQueue()
                q.run    = &crun
                q.step   = QueueStep::HashStream
                q.paths  = &ocache.paths
                q.places = ocache.with_locs
                for var j: *CodegenJob in jobs {
                    q.add(j)
                }

                self._enqueue_queue(
                    &q,
                    self._ci->pool()->get_thread_count(),
                    _th.record(),
                )

                self._ci->pool()->wait_group(CODEGEN_GROUP)
            }

            // walk_carrier and walk_text: in module-path order, each Kairo
            // file outside a flavour's TUs that a TU of it reaches.
            if cgo->sema_agreement != 0 {
                var flavour_of = llvm::DenseMap<u64, u32>()
                var is_mod     = llvm::DenseMap<u64, u32>()
                for var ji: usize = 0; ji < jobs.size(); ++ji {
                    flavour_of.try_emplace(
                        jobs[ji]->fid as u64,
                        flavours[ji] as u32,
                    )
                }

                for var gm: u32 in gmods {
                    is_mod.try_emplace(gm as u64, 0 as u32)
                }

                var entry = jobs.size()
                for var ji: usize = 0; ji < jobs.size(); ++ji {
                    if jobs[ji]->fid == self._file_id {
                        entry = ji
                    }
                }

                for var oi: usize in iface_order {
                    if !jobs[oi]->iface_on {
                        continue
                    }

                    for var f: u32 in jobs[oi]->stream_files {
                        if is_mod.find(f as u64) == is_mod.end() {
                            continue
                        }

                        var at = flavour_of.find(f as u64)
                        if at != flavour_of.end() && at->second == (flavours[oi] as u32) {
                            continue
                        }

                        var slot = ((flavours[oi] as u64) << 32) | (f as u64)
                        var c    = walk_carrier.find(slot)
                        var cj   = oi
                        if c != walk_carrier.end() {
                            cj = c->second as usize
                        } else {
                            if entry < jobs.size()
                                && flavours[entry] == flavours[oi]
                                && flavours[oi] != LIBRARY_FLAVOUR
                                && jobs[entry]->iface_on {
                                cj = entry
                            }

                            // after the read: an insert moves the map's slots
                            walk_carrier.try_emplace(slot, cj as u32)
                            walk_text[cj] += "file " + ObjectCache::clean(
                                Path(self._ci->sm()->get_filename(f)).filename(),
                            ) + "\n"
                        }

                        // every TU that reaches the file, on its carrier's
                        // lines (each TU once per file: stream_files is a set)
                        walk_text[cj] += "by " + jkeys[oi] + "\n"
                    }
                }
            }

            // Serial: each TU's headers, key and store lookup.
            var _tl = TimeRegion("Lookup")
            for var ji: usize = 0; ji < jobs.size(); ++ji {
                var *j     = jobs[ji]
                var writer = ""
                if j->iface_on {
                    var fi = iface_first[flavours[ji] as usize]
                    writer = jkeys[fi].copy() + " " + ocache.paths.of(
                        self._ci->sm()->get_filename(jobs[fi]->fid),
                    )
                }

                // A carrier of findings in files that are no TU of the PCH
                // (walk_carrier): its object depends on which TUs reach them.
                var walk = ""
                if j->iface_on && !walk_text[ji].is_empty() {
                    walk = ObjectCache::hash(walk_text[ji])
                }

                var hdrs = ocache.tu_headers(j->fid, j->stream_files)
                j->time_macro = ocache.tu_time
                var modname = jkeys[ji].copy()
                // A line object's companions first: its key names theirs,
                // since what they define decides what it defines.
                var line = ""
                if j->line_role != 0 {
                    line = "line " + j->words
                    for var c: *CodegenJob in j->companions {
                        line += " " + self._companion_lookup(
                            &ocache,
                            j,
                            c,
                            hdrs,
                            modname,
                        )
                    }
                }

                j->key = ocache.key(
                    j->stream,
                    j->iface_on,
                    hdrs,
                    writer,
                    walk,
                    line,
                )

                var why = ""
                if self._ci->incr.on {
                    self._ci->incr.keys.push(modname.copy() + "\t" + j->key)
                }

                // --force-recompile: no lookup, every TU compiles, and the
                // store is refreshed with what it writes.
                var found = ""
                var hit = !fe->force_recompile
                    && !j->time_macro
                    && j->companions_reused()
                    && ocache.fetch(
                        j->key,
                        j->outs[0],
                        self._ci->kept_path(j->outs[0]),
                        &why,
                        &found,
                    )

                // The object's Sema agreement findings, said again (the
                // post-pass, _agree_emit) as the compile that stored them
                // said them. They name files by content: when one of those
                // has other bytes now (an edit the key does not see, a
                // comment's), the TU compiles and finds them where they are.
                if hit && !found.is_empty() {
                    if !agree_decode(self._ci->sm(), found, &j->agree_found) {
                        j->agree_found.clear()
                        hit = false
                        why = " nothing in the object, but a file its Sema agreement findings point into"
                    }
                }

                if hit {
                    j->replay_hashed()
                    j->reused = true
                    j->ok     = true
                    j->written.push(j->outs[0].copy())
                    ocache.reused += 1
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: reused {modname} ({j->key})",
                    )

                    continue
                }

                j->record = ocache.record_text(
                    ocache.record(
                        j->key,
                        ObjectCache::clean(modname),
                        hash_source(self._ci->sm(), j->fid),
                        j->stream,
                    ),
                )

                ocache.compiled += 1
                if fe->force_recompile {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: compiling {modname} (--force-recompile)",
                    )
                } else if j->time_macro {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: compiling {modname} (a header it reaches expands __DATE__, __TIME__ or __TIMESTAMP__)",
                    )
                } else if why.is_empty() {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: compiling {modname} (not cached)",
                    )
                } else {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: compiling {modname} (changed:{why})",
                    )
                }
            }
        }

        var todo: [*CodegenJob]
        for var j: *CodegenJob in jobs {
            if !j->reused {
                todo.push(j)
            }
        }

        progress_reuse(PROGRESS_CODEGEN, jobs.size() - todo.size())
        progress_begin(PROGRESS_IRGEN, jobs.size())
        progress_begin(PROGRESS_OPT, jobs.size())
        progress_begin(PROGRESS_EMIT, jobs.size())
        progress_reuse(PROGRESS_IRGEN, jobs.size() - todo.size())
        progress_reuse(PROGRESS_OPT, jobs.size() - todo.size())
        progress_reuse(PROGRESS_EMIT, jobs.size() - todo.size())

        // What no key's start built, and some TU needs
        {
            var _ti = TimeRegion("InterfacePCHs")
            for var flavour: usize = 0; flavour < ifaces.size(); ++flavour {
                for var j: *CodegenJob in iface_jobs[flavour] {
                    if ifaces[flavour] == &null && !j->reused {
                        ifaces[flavour] = self._start_interface(
                            &iface_jobs[flavour],
                            flavour,
                            &crun,
                            _ti.record(),
                        )
                    }
                }
            }

            self._ci->pool()->wait_group(INTERFACE_GROUP)
        }

        for var flavour: usize = 0; flavour < ifaces.size(); ++flavour {
            if ifaces[flavour] == &null {
                continue
            }

            var *mine  = &iface_jobs[flavour]
            var *iface = unwrap!(ifaces[flavour])
            iface->log_built()
            if fe->verbose && !iface->ok {
                iface->diag.drain_into(self._ci->diag(), self._ci->sm())
            } else {
                iface->diag.discard()
            }

            if !iface->ok {
                continue
            }

            // What the Sema agreement walk of the PCH found goes to the TU
            // whose file holds the call, whichever TU's stream wrote the
            // body: its object stores the finding and says it again. A TU
            // whose object is reused has it among its stored findings.
            for *f in iface->agree_found {
                var fid       = self._ci->sm()->get_fid(f->at.start)
                var hi: usize = mine->size()
                for var k: usize = 0; k < mine->size(); ++k {
                    if (*mine)[k]->fid == fid {
                        hi = k
                        break
                    }
                }

                // A file that is no TU of the PCH: its carrier takes it
                // (walk_carrier), whose key names the TUs that reach the
                // file. When that TU is reused, its stored findings hold it.
                // A file no TU's stream reached has no carrier (with the
                // cache off, none has): the flavour's first TU says it, and
                // a store keeps no object holding it (agree_unkeyed).
                if hi == mine->size() && !mine->is_empty() {
                    hi = 0
                    var c = walk_carrier.find(
                        ((flavour as u64) << 32) | (fid as u64),
                    )

                    if c != walk_carrier.end() {
                        for var k: usize = 0; k < mine->size(); ++k {
                            if (*mine)[k]->fid == jobs[c->second as usize]->fid {
                                hi = k
                                break
                            }
                        }
                    } else {
                        (*mine)[0]->agree_unkeyed = true
                    }
                }

                if hi == mine->size() || (*mine)[hi]->reused {
                    continue
                }

                (*mine)[hi]->agree_found.push(agree_finding_copy(*f))
            }

            // A body with a place no fill asked for: which TUs take it is
            // not known
            if iface->agree != &null && iface->agree->unasked_places > 0 {
                for var j: *CodegenJob in *mine {
                    j->place_unkeyed = !j->place_keyed
                }
            }

            crun.mounts.add_pch(iface->path, unsafe &iface->pch->Data)
            iface->mounted = true
            for var j: *CodegenJob in *mine {
                j->iface = iface
            }
        }

        // The fan-out. Each TU compiles on a CompilerInstance of its own
        // (CodegenJob::run), so TUs run side by side up to the pool's size
        // (--threads; every logical CPU by default) and the TU count. An early
        // spike capped it at the physical cores (SMT doubled a small program's
        // per-TU time); on the self-host graph (316 TUs) all 24 threads beat 12
        // by 12% of the whole build, so the cap is gone. --print-cg /
        // --print-ir fan out like any other run, each TU's text goes
        // through `printed` which keeps stdout in TU order
        var workers = self._ci->pool()->get_thread_count()
        if workers > todo.size() {
            workers = todo.size()
        }

        // --codegen-threads: an explicit worker count, for measuring.
        if fe->codegen_threads > 0 {
            workers = (fe->codegen_threads as usize)
            if workers > todo.size() {
                workers = todo.size()
            }
        }

        var printed = PrintedStreams()
        if fe->print_cg || fe->print_ir {
            printed.reserve(todo.size())
            for var i: usize = 0; i < todo.size(); ++i {
                todo[i]->streams = &printed
                todo[i]->slot    = i
            }
        }

        // The debug-name rewrite's index (Codegen/Debug/DebugNames.k), when
        // the build emits debug info: every record by its C++ name, built
        // here so the TUs' passes only read it.
        var dbg_names = DebugNameIndex(self._global_scope)
        if todo.size() > 0
            && !is_null_addr(todo[0]->ctx->ci)
            && FlagTranslator::debug_on(todo[0]->ctx->ci->codegen) {
            dbg_names.build(todo[0]->ctx, psym, insts)
            crun.dbg_names = &dbg_names
        }

        // Every mount is in (the interface PCHs above added theirs): build the
        // one in-memory layer all TUs' VFSs share, and drop it after the join,
        // before the PCH buffers its views point into are freed.
        crun.mounts.freeze()
        finally {
            crun.mounts.release()
        }

        {
            var _tr = TimeRegion("Backend")
            if workers <= 1 {
                for var j: *CodegenJob in todo {
                    j->run(&crun)
                    progress_tick(PROGRESS_CODEGEN, j->path)
                }
            } else {
                var q = CodegenQueue()
                q.run = &crun
                for var j: *CodegenJob in todo {
                    q.add(j)
                }

                kairo::Logger::info(
                    kairo::Logger::Stage::Driver,
                    f"codegen: {todo.size()} TU(s) on {workers} worker(s)",
                )

                self._enqueue_queue(&q, workers, _tr.record())

                var unsafe *wrec = time_region("Join")
                time_mark_idle(wrec)
                var _tj = TimeRegion(wrec)
                self._ci->pool()->wait_group(CODEGEN_GROUP)
            }
        }

        printed.finish()
        progress_end(PROGRESS_CODEGEN)
        progress_end(PROGRESS_IRGEN)
        progress_end(PROGRESS_OPT)
        progress_end(PROGRESS_EMIT)
        // The post-pass prints (`kairo: wrote`, [stats]); the line must be gone.
        progress_finish()

        // Post-pass, driver thread, in TU order: what each TU said and wrote,
        // independent of which worker finished first. Every TU ran, a failed
        // one included, so every sink is drained before the verdict.
        if sema_agree_reports(
            self._ci->invocation()->codegen.sema_agreement,
            self._ci->invocation()->codegen.test_sema_agreement_quiet,
        ) {
            self._agree_emit(jobs)
        }

        // The store reads, hashes and writes each object: side by side here,
        // and what there is to say about it below, in TU order
        var founds: [string]
        var stores: [StoreStep]
        for var i: usize = 0; i < jobs.size(); ++i {
            founds.push("")
            stores.push(StoreStep::Skipped)
        }

        for var i: usize = 0; caching && i < jobs.size(); ++i {
            var *job = jobs[i]
            // Stored only when clang said nothing: a stored object's record
            // holds no diagnostics to replay (Incremental.md#diagnostics), so
            // a TU clang warned about compiles again, and says it again,
            // every run. Kairo's own codegen-time reports need no such rule:
            // the key's fill (hash_stream) reports them on every run.
            if !job->ok
                || job->reused
                || job->sink.size() != 0
                || job->written.size() != 1
                // The key says whether the TU compiled under the interface
                // PCH (iface_on); an object compiled without it, after a
                // failed PCH build or clang's retry, is not that key's.
                || job->iface_used != job->iface_on
                || job->agree_unkeyed
                || job->place_unkeyed
                || job->time_macro && !ocache.dates_fixed() {
                continue
            }

            // The Sema agreement pass's findings are stored with the
            // object and said again by the run that reuses it. When
            // they cannot be written down (a file they point into has
            // no bytes at hand), the object is not stored
            if job->agree_found.size() > 0 {
                founds[i] = agree_encode(
                    self._ci->sm(),
                    job->key,
                    job->agree_found,
                )

                if founds[i].is_empty() {
                    stores[i] = StoreStep::NoBytes
                    continue
                }
            }

            var *oc    = &ocache
            var *found = &founds[i]
            var *step  = &stores[i]
            self._ci->pool()->enqueue(
                kairo::SmallFunction<64>(
                    fn () |job, oc, found, step| {
                        *step = StoreStep::Failed
                        if oc->store(job->key, job->written[0], *found) {
                            *step = StoreStep::Stored
                        }
                    },
                ),
                CODEGEN_GROUP,
            )
        }

        self._ci->pool()->wait_group(CODEGEN_GROUP)
        var all_ok = true
        for var i: usize = 0; i < jobs.size(); ++i {
            var *job = jobs[i]
            if stores[i] != StoreStep::Skipped {
                if stores[i] == StoreStep::NoBytes {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: not stored {job->path}: a file its Sema agreement findings point into has no bytes at hand",
                    )
                } else if stores[i] == StoreStep::Failed {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: not stored {job->path}: the object does not carry its key, or the store could not be written",
                    )
                }
            } else if caching && job->ok && !job->reused {
                // Why this object compiles again in the next run.
                var reason = "it has more than one output"
                if job->sink.size() > 0 {
                    reason = "clang reported on it, and a stored object says nothing again"
                } else if job->iface_used != job->iface_on {
                    reason = "it compiled without the interface PCH its key names"
                } else if job->agree_unkeyed {
                    reason = "it carries a Sema agreement finding of the interface PCH in a file its key does not name"
                } else if job->place_unkeyed {
                    reason = "it holds a line of a Kairo file as a value, which its key does not"
                } else if job->time_macro && !ocache.dates_fixed() {
                    reason = "it expands __DATE__, __TIME__ or __TIMESTAMP__, so the object holds when it was built"
                }

                kairo::Logger::info(
                    kairo::Logger::Stage::Driver,
                    f"incremental: not stored {job->path}: {reason}",
                )
            }

            // A companion compiles the line object's stream again: what clang
            // says about it is said once, by the line object, unless the
            // companion failed (a header that differs at its level).
            for var c: *CodegenJob in job->companions {
                if caching
                    && c->ok
                    && !c->reused
                    && c->sink.size() == 0
                    && c->written.size() == 1
                    && !job->place_unkeyed
                    && !(c->time_macro && !ocache.dates_fixed())
                    && !ocache.store(c->key, c->written[0], "") {
                    kairo::Logger::info(
                        kairo::Logger::Stage::Driver,
                        f"incremental: not stored {self._ci->final_path(c->outs[0])}: the object does not carry its key, or the store could not be written",
                    )
                }

                if c->ok {
                    c->sink.discard()
                } else {
                    c->sink.drain_into(self._ci->diag(), self._ci->sm())
                    job->ok = false
                }
            }

            job->sink.drain_into(self._ci->diag(), self._ci->sm())
            // Codegen's OWN reports (EmitIR's I011W, Compiler/Spec/Codegen.md#diagnostics) go to
            // the TU's diag_sink, whose last drain was after sema. Undrained, they
            // were never shown and the sink ICEd in its destructor at exit.
            job->ctx->diag_sink.drain_into(self._ci->diag(), job->ctx->sm)
            if !job->ok {
                all_ok = false
                continue
            }

            if !all_ok {
                continue
            }

            // Only objects are link inputs (pushed below, in init order); the
            // rest are outputs in their own right.
            for var k: usize = 0; k < job->written.size(); ++k {
                kairo::Logger::info(
                    kairo::Logger::Stage::Driver,
                    f"emitted {self._ci->final_path(job->written[k])}",
                )
            }

            // A linking run's extra outputs are named, as the executable is not:
            // the user asked for them and could not have known where they went.
            if self._ci->emits_beside_link() && !self.discovered && job->fid == self._file_id {
                for var k: usize = 0; k < job->written.size(); ++k {
                    if job->kinds[k] == EmitKind::Obj && !self._ci->obj_listed() {
                        continue
                    }

                    io::eprintln(
                        f"kairo: wrote {self._ci->final_path(job->written[k])}",
                    )
                }
            }
        }

        // The objects in initialization order (_init_order), every library
        // TU's ahead of the program's: the link keeps it, and it orders the
        // initializers of one priority.
        if all_ok {
            var rank = llvm::DenseMap<u64, u64>()
            var ord  = self._init_order()
            for var i: usize = 0; i < ord.size(); ++i {
                rank[ord[i] as u64] = (i as u64)
            }

            // A job's key: library TUs, then the program's, each by rank; a
            // fid the walk did not place (none should be) after the ranked.
            var keys: [u64]
            var idx:  [usize]
            for var i: usize = 0; i < jobs.size(); ++i {
                var key = (1 as u64) << 40
                var f   = rank.find(jobs[i]->fid as u64)
                if f != rank.end() {
                    key = f->second
                }

                if !is_library_tu(jobs[i]->ctx->tu) {
                    key += (1 as u64) << 48
                }

                keys.push(key)
                idx.push(i)
            }

            {
                var *kp = &keys
                idx.sort_by(
                    fn (a: *const usize, b: *const usize) |kp| -> Ordering {
                        if (*kp)[*a] != (*kp)[*b] {
                            return (*kp)[*a] <=> (*kp)[*b]
                        }

                        return *a <=> *b
                    },
                )
            }

            for var i: usize in idx {
                var *job = jobs[i]
                for var k: usize = 0; k < job->written.size(); ++k {
                    if job->kinds[k] != EmitKind::Obj {
                        continue
                    }

                    self.result.objects.push(job->written[k].copy())
                    if is_library_tu(job->ctx->tu) {
                        self.result.library_objects += 1
                    }
                }

                // Beside the line object, its companions: one module.
                for var c: *CodegenJob in job->companions {
                    for var k: usize = 0; k < c->written.size(); ++k {
                        if c->kinds[k] == EmitKind::Obj {
                            self.result.objects.push(c->written[k].copy())
                        }
                    }
                }
            }
        }

        // --print-stats includes it: a build's statistics say what the
        // agreement pass found as well.
        if self._ci->invocation()->codegen.sema_agreement_summary || fe->print_stats {
            self._agree_summary(jobs)
        }

        for var j: *CodegenJob? in jobs {
            if j != &null {
                eval if !defined!(NDEBUG) {
                    if j->ctx->codegen_alloc.capacity() != 0 {
                        kairo::std::ice_fail(
                            f"codegen: {j->path} kept its token lists past its compile",
                        )
                    }
                }

                @destroy j
            }
        }

        if caching {
            ocache.gc()
            if fe->print_stats {
                io::eprintln(
                    f"[stats] incremental: {ocache.reused} reused, {ocache.compiled} compiled, {ocache.stored} stored",
                )
            }
        }

        if !all_ok {
            self._stage = TUStage::Failed
            return false
        }

        self._stage = TUStage::Done
        return true
    }

    /// Every TU's Sema agreement findings (its walk's, the interface PCH's
    /// for its file, its reused object's), each into its TU's sink for the
    /// post-pass drain. All TUs first: a call another TU left as clang
    /// resolved it is said to be left, never re-pointed
    /// (agree_left_elsewhere).
    priv fn _agree_emit(self, const jobs: [*CodegenJob]) {
        for var j: *CodegenJob in jobs {
            for const *f in j->agree_found {
                var label = f->label.copy()
                for var o: *CodegenJob in jobs {
                    for const *g in o->agree_found {
                        if agree_left_elsewhere(*f, *g) {
                            label = g->label.copy()
                        }
                    }
                }

                var e = agree_finding_copy(*f)
                e.label = label
                agree_emit(j->ctx, e)
            }
        }
    }

    /// --sema-agreement-summary (and --print-stats): one line on stderr
    /// counting what the Sema agreement pass found over `jobs`, by kind. It counts a TU whose
    /// object was reused (its stored findings) as one that compiled, and
    /// does not depend on whether the findings were reported or on -w.
    priv fn _agree_summary(self, const jobs: [*CodegenJob]) {
        if self._ci->invocation()->codegen.sema_agreement == 0 {
            io::eprintln("kairo: sema agreement: off")
            return
        }

        var kinds:  [string]
        var counts: [usize]
        var total:  usize    = 0
        var files:  usize    = 0
        for var j: *CodegenJob in jobs {
            if j->agree_found.size() > 0 {
                files += 1
            }

            for *f in j->agree_found {
                total += 1
                var at = kinds.size()
                for var k: usize = 0; k < kinds.size(); ++k {
                    if kinds[k] == f->kind {
                        at = k
                        break
                    }
                }

                if at == kinds.size() {
                    kinds.push(f->kind.copy())
                    counts.push(0)
                }

                counts[at] += 1
            }
        }

        var by = ""
        for var k: usize = 0; k < kinds.size(); ++k {
            var sep = if (k == 0) => (" (") else => ", "
            by += sep + f"{kinds[k]} {counts[k]}"
        }

        if !by.is_empty() {
            by += ")"
        }

        io::eprintln(
            f"kairo: sema agreement: {total} finding(s) in {files} of {jobs.size()} file(s){by}",
        )
    }

    /// `fid` has nothing to define (EmitPlan::is_empty, on the preamble plan).
    /// A fid with no context or TU is not empty: it is not a Kairo TU at all,
    /// and the callers already skip those, so this answers only for real ones.
    /// The header sets of every TU in the graph, in graph order, each once:
    /// what phase B's merged PCH holds. One helper for the early build in
    /// _sema and the lookup in _codegen, so both name the same list.
    /// `tu`'s module path, `::`-joined; for a pathless TU, `fallback` (its
    /// file's name, never its directory: a key or record must not depend on
    /// where the checkout is).
    priv fn _module_key(self,
                        sp:             *Speller,
                        tu:             *TranslationUnit?,
                        const fallback: string) -> string {
        var segs = sp->module_segments(tu)
        var out  = ""
        for var i: usize = 0; i < segs.size(); ++i {
            if i > 0 {
                out += "::"
            }

            out += segs[i]
        }

        if out.is_empty() {
            out = Path(fallback).filename()
        }

        return out + pinned_key(tu)
    }

    /// The architecture's row of the lane key table, for the compile's target.
    priv fn _lane_arch(self) -> LaneArch {
        var *t = &self._ci->invocation()->target
        return lane_arch_of(t->arch_name, t->os_name)
    }

    /// The feature words of every level a line object or keyed companion of
    /// the graph compiles at (line_levels), each once, in graph order. Empty
    /// before the backend is up.
    priv fn _graph_line_words(self) -> [string] {
        var out: [string]
        var *be?          = self._ci->backend()
        if be == &null {
            return out
        }

        var arch = self._lane_arch()
        for var other: u32 in self._graph {
            var *sctx? = self._global_scope->get_context(other)
            if sctx == &null || sctx->tu == &null || unwrap!(sctx->tu)->file_target.is_empty() {
                continue
            }

            var lv = line_levels(unwrap!(be), unwrap!(sctx->tu)->file_target, arch)
            if !lv.words.is_empty() && !(lv.words in out) {
                out.push(lv.words.copy())
            }

            for var w in lv.keyed_words {
                if !(w in out) {
                    out.push(w.copy())
                }
            }
        }

        return out
    }

    /// `job` as a line object with its companions, when its file's line
    /// adds features to the compile line (CodegenJob::make_line).
    priv fn _line_job(self, job: *CodegenJob, be: *ClangBackend) {
        var lv = line_levels(be, unwrap!(job->ctx->tu)->file_target, self._lane_arch())
        if !lv.words.is_empty() {
            job->make_line(lv, be->triple())
        }
    }

    /// The store lookup of `c`, a companion of the line object `j`, whose
    /// stream and headers (`hdrs`) are j's, keyed as which object of the file
    /// it is: reused, or given the record its compile writes. Returns the
    /// words j's key adds for it.
    priv fn _companion_lookup(self,
                              ocache:        *ObjectCache,
                              j:             *CodegenJob,
                              c:             *CodegenJob,
                              const hdrs:    string,
                              const modname: string) -> string {
        // The line's words too: a companion defines what the line object
        // reaches at that level.
        var what = if (c->line_role == LINE_KEYED) => ("keyed " + c->key_tag + " " + c->words)
                   else => "companion"
        what += " of " + j->words
        c->time_macro = j->time_macro
        c->key        = ocache->key(j->stream, false, hdrs, "", "", what)
        var why   = ""
        var found = ""
        if !self._ci->invocation()->frontend.force_recompile
            && !c->time_macro
            && ocache->fetch(
                c->key,
                c->outs[0],
                self._ci->kept_path(c->outs[0]),
                &why,
                &found,
            ) {
            c->reused = true
            c->ok     = true
            c->written.push(c->outs[0].copy())
            ocache->reused += 1
            return what + " " + c->key
        }

        var src = hash_source(self._ci->sm(), j->fid)
        c->record = ocache->record_text(
            ocache->record(
                c->key,
                ObjectCache::clean(modname.copy() + " " + what),
                src,
                j->stream,
            ),
        )

        ocache->compiled += 1
        return what + " " + c->key
    }

    priv fn _graph_header_sets(self) -> [unsafe *HeaderSet] {
        var out: [unsafe *HeaderSet]
        for var other: u32 in self._graph {
            var *sctx? = self._global_scope->get_context(other)
            if sctx == &null {
                continue
            }

            var *stu? = sctx->tu
            if stu == &null || stu->header_set == &null {
                continue
            }

            var unsafe *hs = unsafe (stu->header_set as unsafe *HeaderSet)
            var        dup = false
            for var j: usize = 0; j < out.size(); ++j {
                if out[j] == hs {
                    dup = true
                    break
                }
            }

            if !dup {
                out.push(hs)
            }
        }

        return out
    }

    /// The hash of `fid`'s bytes an object's record holds; "" with no buffer
    /// Builds the interface PCH of `jobs` on a worker of its own, billing its
    /// time to `rec`. The caller joins INTERFACE_GROUP before it reads it
    priv fn _start_interface(self,
                             jobs:    *[*CodegenJob],
                             flavour: usize,
                             run:     *CodegenRun,
                             rec:     unsafe *TimeReport::Record) -> *InterfacePCH {
        // The plans first, side by side: the stream runs each, and so does
        // each TU's compile. Each TU has its plan already (GraphFacts); this
        // puts them under the assigned homes (CodegenJob::make_plan), before
        // a second reader of any can start
        {
            var _tp = TimeRegion("InterfacePlans")
            for var j: *CodegenJob in *jobs {
                self._ci->pool()->enqueue(
                    kairo::SmallFunction<64>(
                        fn () |j, run| { j->make_plan(run) },
                    ),
                    CODEGEN_GROUP,
                )
            }

            self._ci->pool()->wait_group(CODEGEN_GROUP)
        }

        var *iface = @create InterfacePCH()
        iface->path = HeaderSet::vfs_root() + f"/pch/interface-{flavour}.pch"
        for var j: *CodegenJob in *jobs {
            iface->add(j->ctx, j->fid, j->ksize, j->plan)
        }

        var *icg = &self._ci->invocation()->codegen
        if icg->sema_agreement != 0 {
            iface->agree_start(
                icg->sema_agreement_repair != 0,
                self._ci->invocation()->frontend.verbose,
            )
        }

        self._ci->pool()->enqueue(
            kairo::SmallFunction<64>(
                fn () |iface, run, rec| {
                    var _kt = TimeReport::Worker(rec)
                    iface->build(
                        run->be,
                        run->merged,
                        &run->mounts,
                        run->psym,
                        run->instances,
                    )
                },
            ),
            INTERFACE_GROUP,
        )

        return iface
    }

    /// Schedules `q` (biggest TU first) and hands it to `workers` pool
    /// tasks, at most one per TU, each billing its time to `rec`. The caller
    /// joins CODEGEN_GROUP.
    priv fn _enqueue_queue(self,
                           q:       *CodegenQueue,
                           workers: usize,
                           rec:     unsafe *TimeReport::Record) {
        q->schedule()
        var n = workers
        if n > q->size() {
            n = q->size()
        }

        // A pool that reports no threads still runs what it is given.
        if n == 0 && q->size() > 0 {
            n = 1
        }

        for var w: usize = 0; w < n; ++w {
            self._ci->pool()->enqueue(
                kairo::SmallFunction<64>(
                    fn () |q, rec| {
                        var _kt = TimeReport::Worker(rec)
                        q->work()
                    },
                ),
                CODEGEN_GROUP,
            )
        }
    }

    /// --interface-pch: auto = 3 (IFACE_PCH_MIN_BYTES); off = 0; on = 1
    /// whatever the size. Under --verbose a failed build's clang diagnostics are
    /// reported in every mode that builds one (the TUs report the same ones from
    /// their whole streams otherwise).
    priv fn _iface_pch_mode(self) -> u8 {
        var *fe = &self._ci->invocation()->frontend
        if fe->interface_pch == "off" {
            return 0
        }

        if fe->interface_pch == "on" {
            return 1
        }

        return 3
    }

    // not priv: _codegen's pool tasks call it.
    priv fn _tu_is_empty(self, fid: u32) -> bool {
        var *ctx? = self._global_scope->get_context(fid)
        if ctx == &null || ctx->tu == &null {
            return false
        }

        var cg = CodegenContext(
            ctx,
            &null,
            unwrap!(self._ci->pp())->get_symbol_table(),
            self._global_scope->instances(),
        )

        // Nearly every TU declares something of its own, which is read off
        // its declarations; only one that does not needs its whole plan,
        // to see whether it is an instance's home.
        var roots = EmitPlan(&cg, PlanMode::Preamble)
        if roots.own_roots_define() {
            eval if !defined!(NDEBUG) {
                var whole = EmitPlan(&cg, PlanMode::Preamble)
                whole.run()
                if whole.is_empty() {
                    kairo::std::ice_fail(
                        r"_tu_is_empty: a TU with a declaration of its own planned empty",
                    )
                }
            }

            return false
        }

        var plan = EmitPlan(&cg, PlanMode::Preamble)
        plan.run()
        return plan.is_empty()
    }

    // Post-stage dump helpers

    priv fn _dump_tokens(self) {
        var *tokens? = self._ci->tcm()->get_tokens(self._file_id)
        if tokens == &null {
            io::println(f"-- token stream: {self.path.full_path()} (none) --")
            return
        }

        var printer = TokenPrinter(
            self._ci->tcm(),
            self._ci->invocation()->diag.no_color,
        )

        printer.print_stream(tokens, self.path.full_path())
    }

    /// --dump-preprocessed: reconstruct macro-expanded source text from the
    /// finalized token buffer and print it to stdout. This is the ONLY
    /// stdout-emitting form of the preprocessor's output --preprocess alone
    /// stops the pipeline after preprocessing with no extra output, matching
    /// every other stops_at_* flag.
    ///
    ///        Spelling comes from TokenText::resolve() (the sole sanctioned text
    ///        accessor, see Token/TokenText.k), which already unwraps macro
    ///        expansion chains to their substituted identity. TkNewLine is
    ///        special-cased to a real byte instead of resolve()'s escaped debug
    ///        rendering (`"\\n"`), since this is meant to read back as source,
    ///        not as a token dump.
    ///
    ///        The lexer doesn't emit TkWhitespace for ordinary inter-token gaps
    ///        on a line (only newlines are real tokens, verified against
    ///        --print-tokens output), so original spacing isn't recoverable from
    ///        the buffer. A single space is inserted before every content token
    ///        that isn't the first on its line instead; this over-spaces
    ///        one-character punctuation ("( )" instead of "()") but stays
    ///        readable, matching the eyeball-aid framing for this flag.
    priv fn _dump_preprocessed_source(self) {
        var *tokens? = self._ci->tcm()->get_tokens(self._file_id)
        if tokens == &null {
            io::println(
                f"-- preprocessed source: {self.path.full_path()} (none) --",
            )

            return
        }

        var *tcm = self._ci->tcm()
        var *ctx? = self._global_scope->get_context(self._file_id)
        var out:          string = ""
        var at_line_start        = true
        for var i: usize = 0; i < tokens->size(); ++i {
            var *tok = tokens->get(i)
            if tok->kind == TokenKind::TkNewLine {
                out += "\n"
                at_line_start = true
                continue
            }

            if tok->kind == TokenKind::TkWhitespace {
                continue
            }

            if tok->kind == TokenKind::TkEof {
                continue
            }

            if tok->kind == TokenKind::TkFileStart {
                continue
            }

            if tok->kind == TokenKind::TkFileEnd {
                continue
            }

            if !at_line_start {
                out += " "
            }

            at_line_start = false
            // a C macro marker's name is in its TU entry, not in the token
            if tok->kind == TokenKind::TkForeignMacro && ctx != &null && unwrap!(ctx)->tu != &null {
                out += unwrap!(unwrap!(ctx)->tu)->foreign_macro_text(tok->imm)
                continue
            }

            var text = TokenText::resolve(*tok, tcm)
            out += *text.get_text()
        }

        io::println(f"{out}")
    }

    priv fn _dump_macros(self) {
        var *pp? = self._ci->pp()
        if pp == &null {
            return
        }

        var *mt = pp->get_macro_table()
        var *st = pp->get_symbol_table()
        if is_null_addr(mt) || is_null_addr(st) {
            return
        }

        io::println(f"-- macro table: {self.path.full_path()} --")
        // One row per macro this graph defines, builtin/std included: they share
        // the table, and hiding them would make the count disagree with
        // PreProcessor::macro_count(). Keyed by fid because that is the table's
        // ownership index; `_fids` is the set this action preprocessed.
        for var fid: u32 in self._fids {
            var entries = mt->entries_of_fid(fid)
            for var i: usize = 0; i < entries.size(); ++i {
                var *e = entries[i]
                if is_null_addr(e->decl) {
                    continue
                }

                var unsafe *name = st->resolve(e->name_sym)
                var        nm    = "?"
                if name != &null {
                    nm = name->copy()
                }

                var nparams: usize = e->decl->params_spec.size()
                var shape          = f"{nparams} param(s)"
                if e->decl->is_variadic {
                    shape = f"{nparams} param(s) + variadic"
                }

                var full = self._ci->sm()->get_line_col(e->decl->range.start)
                io::println(
                    f"macro {nm}: {shape}, defined at {full.path.full_path()}:{full.line}:{full.column}",
                )
            }
        }
    }

    priv fn _dump_imports(self) {
        io::println(f"-- imports: {self.path.full_path()} --")
        for var fid: u32 in self._fids {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null {
                continue
            }

            var *tu? = ctx->tu
            if tu == &null {
                continue
            }

            io::println(f"fid {fid}: {tu->import_edges.size()} edge(s)")
            for var i: usize = 0; i < tu->import_edges.size(); ++i {
                var *edge = tu->import_edges.at(i) // *ImportEdge
                var *id? = dyn_cast_if_present<Declarations::ImportDecl>(
                    edge->decl,
                )

                if id == &null {
                    continue
                }

                io::println(
                    f"  {Self::_import_label(unwrap!(ctx), unwrap!(id))} -> fid {edge->target_fid}",
                )
            }

            // only resolved, so no edge: the module is not loaded for it
            for var i: usize = 0; i < tu->imports.size(); ++i {
                var *id? = dyn_cast_if_present<Declarations::ImportDecl>(
                    *tu->imports.get(i),
                )

                if id != &null && unwrap!(id)->untaken && !unwrap!(id)->names_items() {
                    io::println(
                        f"  {Self::_import_label(unwrap!(ctx), unwrap!(id))} resolves to fid {unwrap!(id)->resolved_fid}",
                    )
                }
            }
        }
    }

    /// `[kind] a::b::c as x` for --print-imports: the import's shape (plain,
    /// wildcard, selective, macro, qualified; block and untaken appended)
    /// and its path as written.
    priv static fn _import_label(ctx: *ASTContext, id: *Declarations::ImportDecl) -> string {
        // path spelling: a::b::c
        var path: string = ""
        for var s: usize = 0; s < id->path_segments.size(); ++s {
            if s > 0 {
                path += "::"
            }

            path += ctx->get_spelling(id->path_segments[s])
        }

        // edge shape label
        var kind: string = "plain"
        if !id->qualified_path.is_empty() {
            // named by its full path, never written as an import
            kind = "qualified"
            path = id->qualified_path.copy()
        } else if id->is_wildcard {
            kind = "wildcard"
        } else if id->has_items {
            kind = "selective"
        } else if id->last_seg_is_macro {
            kind = "macro"
        }

        if id->block_scoped {
            kind += ", block"
        }

        if id->untaken {
            kind += ", untaken"
        }

        var alias: string = ""
        if id->has_alias {
            alias = f" as {ctx->get_spelling(id->alias)}"
        }

        return f"[{kind}] {path}{alias}"
    }

    /// Dump the built import overlays (phase I output): per fid, each folded name
    /// key and its targets (kind, source fid, visibility, origin import shape).
    /// Runs AFTER ImportResolution in _sema, so the overlay is populated. Pairs
    /// with _dump_imports (edges) the way --print-symbols pairs with the parse.
    priv fn _dump_overlays(self) {
        io::println(f"-- overlays: {self.path.full_path()} --")
        for var fid: u32 in self._fids {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null {
                continue
            }

            var *tu? = ctx->tu
            if tu == &null {
                continue
            }

            var *ov? = tu->import_overlay
            if ov == &null {
                io::println(f"fid {fid}: (no overlay)")
                continue
            }

            io::println(f"fid {fid}: {ov->size()} overlay key(s)")

            // The injected prelude is not in the source, so naming it here is the
            // only place a reader can see WHY builtin's names are in this overlay.
            for var pi: usize = 0; pi < tu->imports.size(); ++pi {
                var **pslot = tu->imports.at(pi)
                if is_null_addr(pslot) {
                    continue
                }

                var *pimp? = dyn_cast<Declarations::ImportDecl>(*pslot)
                if pimp == &null {
                    continue
                }

                if !pimp->is_prelude {
                    continue
                }

                // One prelude: builtin's wildcard. std has none; it is imported
                // by name (`import std::io`) like any other module. A plain one
                // is the nameless edge to alloc.k for `@create`, or to a
                // module the file names by full path.
                if !pimp->qualified_path.is_empty() {
                    io::println(
                        f"  <qualified> {pimp->qualified_path} (src=fid {pimp->resolved_fid})",
                    )

                    continue
                }

                if !pimp->is_wildcard {
                    io::println(
                        f"  <prelude> alloc edge for @create / @destroy (src=fid {pimp->resolved_fid})",
                    )

                    continue
                }

                io::println(
                    f"  <prelude> import builtin::* (src=fid {pimp->resolved_fid})",
                )
            }

            var *imms?                      = ctx->get_imm_table()
            var rows:  [ImportOverlay::Row]
            ov->collect_rows(&rows)
            for var i: usize = 0; i < rows.size(); ++i {
                var row = rows[i]
                var name = if (imms == &null) => ("<?>") else => imms->get_ident(row.key)
                var amb = if (row.entry->is_ambiguous()) => (" [AMBIGUOUS]") else => ""
                if row.entry->is_ambiguous() && row.entry->lazy {
                    amb += " (reported at use)"
                }

                io::println(
                    f"  {name}: {row.entry->targets.size()} target(s){amb}",
                )

                for var t: usize = 0; t < row.entry->targets.size(); ++t {
                    var tg  = row.entry->targets[t]
                    var hid = if (tg.hidden) => (" hidden") else => ""
                    io::println(
                        f"    - {_overlay_kind_str(tg.kind)} src=fid {tg.src_fid} vis={_overlay_vis_str(tg.vis)}{hid}",
                    )
                }
            }
        }
    }

    /// --dump-import-uses: per TU, its written imports and every name the overlay
    /// answered, attributed to the import(s) that folded it, with the spelled
    /// use sites NameLookup logged (ImportUseLog). The input of
    /// Scripts/check.py imports, which turns wildcard imports into selective or
    /// qualified ones and drops dead ones; it trusts this dump to be complete,
    /// so a name looked up with no spelled site is still listed (`implicit`).
    ///
    /// Format (one object): {"version": 1, "tus": [{"fid", "path", "imports":
    /// [{"idx", "path", "line", "wildcard", "selective", "module_only", "ffi",
    /// "pub", "resolved_fid", "resolved_path"}], "names": [{"name", "origins":
    /// [import idx], "src_fids", "sites": [[offset, line, col]], "implicit",
    /// "foreign"}]}]}. `foreign` counts sites outside the TU's own file (a macro
    /// body, an imported node T read through this overlay).
    priv fn _dump_import_uses(self, const out_path: string) {
        var *sm             = self._ci->sm()
        var o:       string = "{\"version\": 1, \"tus\": ["
        var first_tu        = true
        for var fid: u32 in self._fids {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null {
                continue
            }

            var *tu? = ctx->tu
            if tu == &null || tu->is_foreign {
                continue
            }

            var *ov? = tu->import_overlay
            if ov == &null || ov->uses == &null {
                continue
            }

            var *imms? = ctx->get_imm_table()
            if imms == &null {
                continue
            }

            if !first_tu {
                o += ",\n"
            }

            first_tu = false
            o += "{" + f"\"fid\": {fid}, \"path\": {json_string(sm->get_filename(fid))}, \"imports\": ["

            // The written imports, in source order; an origin is named by its
            // index here. The prelude is listed (so indices match tu->imports)
            // but flagged: the lint never touches it.
            var decls: [*Declarations::ImportDecl?]
            for var pi: usize = 0; pi < tu->imports.size(); ++pi {
                var **pslot                            = tu->imports.at(pi)
                var imp:    *Declarations::ImportDecl? = null
                if !is_null_addr(pslot) {
                    imp = dyn_cast<Declarations::ImportDecl>(*pslot)
                }

                decls.push(imp)
                if pi > 0 {
                    o += ", "
                }

                if imp == &null {
                    o += "null"
                    continue
                }

                var path: string = ""
                for var si: usize = 0; si < imp->path_segments.size(); ++si {
                    if si > 0 {
                        path += "::"
                    }

                    path += ctx->get_spelling(imp->path_segments[si])
                }

                var line: usize = 0
                if imp->range.start.id != 0 && !imp->is_prelude {
                    var lc = sm->get_line_col(imp->range.start)
                    line = lc.line
                }

                var rpath: string = ""
                if imp->resolved_fid != 0 {
                    rpath = sm->get_filename(imp->resolved_fid)
                }

                var is_ffi = imp->path_segments.size() == 0 && !imp->is_prelude
                o += "{" + f"\"idx\": {pi}, \"path\": {json_string(path)}, \"line\": {line}, " + f"\"wildcard\": {_json_bool(imp->is_wildcard)}, \"selective\": {_json_bool(imp->has_items)}, " + f"\"anchor\": {json_string(_import_anchor(imp))}, \"ffi\": {_json_bool(is_ffi)}, " + f"\"prelude\": {_json_bool(imp->is_prelude)}, \"pub\": {_json_bool(imp->is_public() || imp->is_protected())}, " + f"\"resolved_fid\": {imp->resolved_fid}, \"resolved_path\": {json_string(rpath)}" + "}"
            }

            o += "], \"names\": ["

            // Group the log by key, first-hit order.
            var order: [u32]
            var slot           = llvm::DenseMap<u64, u64>()
            var sites: [[u32]]
            var *log?          = ov->uses
            for var k: usize = 0; k < unwrap!(log)->keys.size(); ++k {
                var key       = unwrap!(log)->keys[k] as u64
                var it        = slot.find(key)
                var at: usize = 0
                if it == slot.end() {
                    at        = order.size()
                    slot[key] = at as u64
                    order.push(unwrap!(log)->keys[k])
                    sites.push(Vector<u32>())
                } else {
                    at = it->second as usize
                }

                sites[at].push(unwrap!(log)->ats[k])
            }

            var first_name = true
            for var n: usize = 0; n < order.size(); ++n {
                var *entry? = ov->entry(order[n])
                if entry == &null {
                    continue
                }

                var origins: string = ""
                var fids:    string = ""
                var any             = false
                for var t: usize = 0; t < entry->targets.size(); ++t {
                    var tg = entry->targets[t]
                    if tg.hidden {
                        continue
                    }

                    var *od? = dyn_cast_if_present<Declarations::ImportDecl>(
                        tg.origin,
                    )

                    if od == &null || od->is_prelude {
                        continue
                    }

                    for var d: usize = 0; d < decls.size(); ++d {
                        if decls[d] != od && !_also_brings(decls[d], od, tg.src_fid) {
                            continue
                        }

                        if any {
                            origins += ", "
                            fids += ", "
                        }

                        any = true
                        origins += f"{d}"
                        fids += f"{tg.src_fid}"
                    }
                }

                // Answered by the builtin prelude alone: no written import to lint.
                if !any {
                    continue
                }

                var implicit: usize  = 0
                var foreign:  usize  = 0
                var seen             = llvm::DenseSet<u32>()
                var sl:       string = ""
                for var s: usize = 0; s < sites[n].size(); ++s {
                    var raw = sites[n][s]
                    if raw == 0 {
                        implicit += 1
                        continue
                    }

                    var res = sm->resolve(SourceLocation::from_raw(raw))
                    if (res.fid as u32) != fid {
                        foreign += 1
                        continue
                    }

                    if !seen.insert(raw).second {
                        continue
                    }

                    var lc = sm->get_line_col(SourceLocation::from_raw(raw))
                    if sl.size() > 0 {
                        sl += ", "
                    }

                    sl += f"[{res.offset}, {lc.line}, {lc.column}]"
                }

                if !first_name {
                    o += ", "
                }

                first_name = false
                o += "\n  {" + f"\"name\": {json_string(imms->get_ident(order[n]))}, \"origins\": [{origins}], " + f"\"src_fids\": [{fids}], \"implicit\": {implicit}, \"foreign\": {foreign}, \"sites\": [{sl}]" + "}"
            }

            o += "]}"
        }

        o += "]}\n"
        if !Path::write_file(out_path, o) {
            self._ci->diag()->report(
                DiagID::U023E,
                f"cannot write import-use dump '{out_path}'",
            ).emit()
        }
    }

    /// --dump-interface / --dump-deps (Compiler/Spec/IncrementalSema.md has
    /// both formats and Scripts/fuzz.py incremental reads them). Files are sorted
    /// by module path and every list inside one is sorted, so two runs, two
    /// checkouts and two import orders write the same bytes; the only
    /// absolute path is the top-level `root` (the working directory), and a
    /// file's `path` is relative to it, or empty for a file outside it (the
    /// bundled library), which its module path still names.
    priv fn _dump_incremental(self, const iface_path: string, const deps_path: string) {
        var _t     = TimeRegion("IncrDump")
        var *psym  = unwrap!(self._ci->pp())->get_symbol_table()
        var root   = Path::cwd().path_data
        var prefix = root.copy() + "/"

        // Sorted by (module, path): the order of every file list below.
        var idx: [usize]
        for var i: usize = 0; i < self._incr.size(); ++i {
            idx.push(i)
        }

        var *ff = &self._incr
        idx.sort_by(
            fn (a: *const usize, b: *const usize) |ff| -> Ordering {
                var c = (*ff)[*a].mod_path <=> (*ff)[*b].mod_path
                if c != Ordering::Equal {
                    return c
                }

                c = (*ff)[*a].path <=> (*ff)[*b].path
                if c != Ordering::Equal {
                    return c
                }

                return *a <=> *b
            },
        )

        var overlays = llvm::DenseMap<u64, *TranslationUnit>()
        for var fid: u32 in self._fids {
            var *c? = self._global_scope->get_context(fid)
            if c != &null && c->tu != &null && unwrap!(c->tu)->import_overlay != &null {
                overlays[unwrap!(unwrap!(c->tu)->import_overlay) as usize as u64] = unwrap!(c->tu)
            }
        }

        var rec = self._ci->incr.on
        var head = "{\"version\": 1, \"root\": " + json_string(root) + ", \"files\": ["
        var io_: string = head.copy()
        var do_: string = head.copy()
        for var i: usize = 0; i < idx.size(); ++i {
            var *f          = &self._incr[idx[i]]
            var rel: string = ""
            if f->path.size() > prefix.size() && has_at(f->path, 0, prefix) {
                rel = f->path[prefix.size()..].copy()
            }

            var who = "\n{\"module\": " + json_string(f->mod_path) + ", \"path\": " + json_string(
                rel,
            )

            if i > 0 {
                io_ += ","
                do_ += ","
            }

            var io_at = io_.size()
            var do_at = do_.size()

            io_ += who.copy() + ", \"phase\": " + json_string(
                f->phase,
            ) + ", \"hash\": " + json_string(f->hash) + ", \"macros\": " + json_string(
                f->macros,
            ) + ", \"decls\": ["
            for var k: usize = 0; k < f->decls.size(); ++k {
                io_ += (if (k > 0) => (",\n  ") else => "\n  ") + f->decls[k]
            }

            io_ += "], \"scopes\": ["
            for var k: usize = 0; k < f->scopes.size(); ++k {
                io_ += (if (k > 0) => (",\n  ") else => "\n  ") + f->scopes[k]
            }

            io_ += "]}"

            if deps_path.is_empty() && !rec {
                continue
            }

            var deps = FileDeps{}
            var *c?  = self._global_scope->get_context(f->fid)
            if c != &null {
                incr_resolve_deps(
                    c->tu,
                    self._global_scope,
                    psym,
                    &overlays,
                    &deps,
                )
            }

            do_ += who + ", \"surface\": ["
            for var k: usize = 0; k < deps.surface.size(); ++k {
                do_ += (if (k > 0) => (", ") else => "") + json_string(
                    deps.surface[k],
                )
            }

            do_ += "], \"names\": ["
            for var k: usize = 0; k < deps.names.size(); ++k {
                do_ += (if (k > 0) => (",\n  ") else => "\n  ") + deps.names[k]
            }

            // Overlay rows are `<module>\t<name>`, sorted: one object per
            // module, its names in order.
            do_ += "], \"overlay\": ["
            var cur:  string = ""
            var open_        = false
            for var k: usize = 0; k < deps.overlay.size(); ++k {
                var row        = deps.overlay[k].copy()
                var cut: usize = 0
                while cut < row.size() && row.data()[cut] != ('\t' as u8) {
                    cut += 1
                }

                var of_ = row[0..cut].copy()
                var name = if (cut < row.size()) => (row[cut + 1..].copy()) else => ""
                if (!open_) || of_ != cur {
                    if open_ {
                        do_ += "]},"
                    }

                    do_ += "\n  {\"of\": " + json_string(of_) + ", \"names\": ["
                    cur   = of_.copy()
                    open_ = true
                } else {
                    do_ += ", "
                }

                do_ += json_string(name)
            }

            if open_ {
                do_ += "]}"
            }

            // Declaration rows: the checked tree's, then the hooks'.
            var rows = copy_strings(f->rows)
            for var k: usize = 0; k < deps.rows.size(); ++k {
                rows.push(deps.rows[k].copy())
            }

            rows.sort()
            do_ += "], \"decls\": ["
            var prev:  string = ""
            var first_        = true
            for var k: usize = 0; k < rows.size(); ++k {
                if rows[k] == prev {
                    continue
                }

                prev = rows[k].copy()
                var cut: usize = 0
                while cut < prev.size() && prev.data()[cut] != ('\t' as u8) {
                    cut += 1
                }

                var part = prev[0..cut].copy()
                var id = if (cut < prev.size()) => (prev[cut + 1..].copy()) else => ""
                do_ += (if (first_) => ("\n  ") else => ",\n  ") + "{\"id\": " + json_string(
                    id,
                ) + ", \"part\": " + json_string(part) + "}"
                first_ = false
            }

            do_ += "]}"
            // Incremental Sema's per-module record (Driver/ModuleRecords.k):
            // the same two entries the dumps print, plus the files it imports.
            if rec {
                var imps = ""
                if c != &null && c->tu != &null {
                    for var k: usize = 0; k < unwrap!(c->tu)->import_edges.size(); ++k {
                        var *e = unwrap!(c->tu)->import_edges.get(k)
                        // Kairo modules only: a header's ffi closure is
                        // thousands of files per TU, and the manifest
                        // already hashes every header of the run.
                        if is_null_addr(e)
                            || e->target_fid == u32::MAX
                            || self._ci->is_foreign_fid(e->target_fid) {
                            continue
                        }

                        imps += (if (imps.is_empty()) => ("") else => ", ") + json_string(
                            self._ci->sm()->get_filename(e->target_fid),
                        )
                    }
                }

                var name = if (f->mod_path.is_empty()) => (f->path.copy())
                           else => f->mod_path.copy()
                // The same facts as lines the invalidation rules read
                // (Sema/Incremental/Plan.k), with the TU's diagnostics.
                var pm = PlanModule()
                pm.name       = name.copy()
                pm.path       = f->path.copy()
                pm.hash       = f->hash.copy()
                pm.macros     = f->macros.copy()
                pm.decls      = copy_strings(f->plain_decls)
                pm.scopes     = copy_strings(f->plain_scopes)
                pm.surface    = deps.surface
                pm.names      = deps.plain_names
                pm.overlay    = deps.overlay
                pm.diag       = f->diag.copy()
                pm.diag_files = copy_strings(f->diag_files)
                var plast: string = ""
                for var k: usize = 0; k < rows.size(); ++k {
                    if rows[k] != plast {
                        plast = rows[k].copy()
                        pm.rows.push(plast.copy())
                    }
                }

                self._ci->incr.mod_plan.push(pm)
                self._ci->incr.mod_names.push(name)
                self._ci->incr.mod_hash.push(f->hash.copy())
                self._ci->incr.mod_json.push(
                    "\"imports\": [" + imps + "],\n\"interface\": " + io_[io_at + 1..].copy() + ",\n\"deps\": " + do_[do_at + 1..].copy() + "\n",
                )
            }
        }

        io_ += "\n]}\n"
        do_ += "\n]}\n"
        if (!iface_path.is_empty()) && !Path::write_file(iface_path, io_) {
            self._ci->diag()->report(
                DiagID::U023E,
                f"cannot write interface dump '{iface_path}'",
            ).emit()
        }

        if (!deps_path.is_empty()) && !Path::write_file(deps_path, do_) {
            self._ci->diag()->report(
                DiagID::U023E,
                f"cannot write dependency dump '{deps_path}'",
            ).emit()
        }
    }

    priv fn _dump_symbols(self, tu: *TranslationUnit, ctx: *ASTContext, opts: PrintOptions) {
        var tu_dc: *DeclContext = tu
        self._dump_symbols_dc(tu_dc, ctx, opts, "<tu>")
    }

    priv fn _dump_symbols_dc(self,
                             dc:         *DeclContext?,
                             ctx:        *ASTContext,
                             opts:       PrintOptions,
                             const qual: string) {
        if dc == &null {
            return
        }

        var p = Painter(opts)
        p.paint(Color::NodeKind, f"scope {qual}")
        if dc->dc_symbols == &null {
            p.paint(Color::Dim, "  (no table)")
            p.newline()
        } else {
            var *tbl? = dc->dc_symbols
            if unwrap!(tbl)->is_frozen() {
                p.paint(Color::Dim, f"  ({unwrap!(tbl)->size()} names, frozen)")
            } else {
                p.paint(
                    Color::Error,
                    f"  ({unwrap!(tbl)->size()} names, NOT FROZEN)",
                )
            }

            p.newline()

            var entries: [SymbolTable::Entry]
            unwrap!(tbl)->collect_entries(&entries)
            for var ei: usize = 0; ei < entries.size(); ++ei {
                var *cell = entries[ei].cell
                if is_null_addr(cell) {
                    continue
                }

                // Name header: idents/ctor/dtor decode from the key; operators
                // cannot (the key packs TokenKind hashes lossily), so render them
                // from the first decl's op_token via get_spelling: the exact
                // source bytes the user wrote.
                var name = entries[ei].name.describe(ctx)
                if entries[ei].name.is_op() {
                    var *od? = cell->get(0)
                    if od != &null && isa<Declarations::FunctionDecl>(od) {
                        var *f          = cast<Declarations::FunctionDecl>(od)
                        var opr: string = "op "
                        for var ti: usize = 0; ti < f->op_token.size(); ++ti {
                            opr += ctx->get_spelling(f->op_token[ti])
                        }

                        name = opr.copy()
                    }
                }

                var n = cell->size()
                p.paint(Color::Ident, name)
                if n > 1 {
                    p.paint(Color::Dim, f"  [overloaded x{n}]")
                }

                p.newline()
                for var di: usize = 0; di < n; ++di {
                    var *d? = cell->get(di)
                    if d == &null {
                        continue
                    }

                    p.paint(Color::Tree, "    ")
                    p.put(DeclPrinter::print(d, ctx, opts))
                    p.newline()
                }
            }
        }

        io::println(f"{p.out}")

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            var child: *DeclContext? = null
            var name:  string        = ""

            if isa<Declarations::ClassDecl>(d) {
                var *n = cast<Declarations::ClassDecl>(d)
                child = n
                name = ctx->get_spelling(n->name) + _sym_spec_suffix(
                    ctx,
                    opts,
                    n->spec_kind,
                    n->spec_args,
                    n->generic_params,
                )
            } else if isa<Declarations::StructDecl>(d) {
                var *n = cast<Declarations::StructDecl>(d)
                child = n
                name = ctx->get_spelling(n->name) + _sym_spec_suffix(
                    ctx,
                    opts,
                    n->spec_kind,
                    n->spec_args,
                    n->generic_params,
                )
            } else if isa<Declarations::UnionDecl>(d) {
                var *n = cast<Declarations::UnionDecl>(d)
                child = n
                name = ctx->get_spelling(n->name) + _sym_spec_suffix(
                    ctx,
                    opts,
                    n->spec_kind,
                    n->spec_args,
                    n->generic_params,
                )
            } else if isa<Declarations::InterfaceDecl>(d) {
                var *n = cast<Declarations::InterfaceDecl>(d)
                child = n
                name = ctx->get_spelling(n->name) + _sym_spec_suffix(
                    ctx,
                    opts,
                    n->spec_kind,
                    n->spec_args,
                    n->generic_params,
                )
            } else if isa<Declarations::EnumDecl>(d) {
                var *n = cast<Declarations::EnumDecl>(d)
                child = n
                name = ctx->get_spelling(n->name) + _sym_spec_suffix(
                    ctx,
                    opts,
                    n->spec_kind,
                    n->spec_args,
                    n->generic_params,
                )
            } else if isa<Declarations::ModuleDecl>(d) {
                var *n = cast<Declarations::ModuleDecl>(d)
                child = n
                name  = ctx->get_spelling(n->name)
            } else if isa<Declarations::ExtensionDecl>(d) {
                var *n = cast<Declarations::ExtensionDecl>(d)
                child = n
                name  = "<extension>"
            }

            if child == &null {
                continue
            }

            self._dump_symbols_dc(child, ctx, opts, f"{qual}::{name}")
        }
    }

    priv fn _dump_mem_stats(self) {
        if !self._ci->invocation()->frontend.print_stats {
            return
        }

        var total_bytes:  usize = 0
        var total_slabs:  usize = 0
        var total_allocs: usize = 0
        var tu_count:     usize = 0

        for var fid: u32 in self._fids {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx == &null {
                continue
            }

            var p = ctx->mem_profile()
            total_bytes += p.0
            total_slabs += p.1
            total_allocs += p.2
            tu_count += 1
        }

        var retained_blocks: usize = 0
        var retained_bytes:  usize = 0
        GlobalRecycler::instance()->stats(&retained_blocks, &retained_bytes)

        io::eprintln(f"[stats] mem: TU contexts:        {tu_count}")
        io::eprintln(
            f"[stats] mem: arena live bytes:   {total_bytes / (1024*1024)} MB ({total_bytes} B)",
        )

        io::eprintln(f"[stats] mem: arena slabs:        {total_slabs}")
        io::eprintln(f"[stats] mem: alloc calls:        {total_allocs}")
        io::eprintln(
            f"[stats] mem: bytes / alloc:      {if (total_allocs > 0) => (total_bytes / total_allocs) else => 0}",
        )

        io::eprintln(
            f"[stats] mem: recycler retained:  {retained_bytes / (1024*1024)} MB ({retained_blocks} blocks)",
        )

        {
            var b_pp:    usize = 0
            var b_ix:    usize = 0
            var b_ast:   usize = 0
            var b_sem:   usize = 0
            var b_scr:   usize = 0
            var b_str:   usize = 0
            var cg_held: usize = 0
            var cg_all:  usize = 0
            var top_fid: u32   = 0
            var top_b:   usize = 0
            for var fid: u32 in self._fids {
                var *c? = self._global_scope->get_context(fid)
                if c == &null {
                    continue
                }

                b_pp += c->pp_alloc.profile().bytes_allocated
                b_ix += c->index_alloc.profile().bytes_allocated
                b_ast += c->ast_alloc.profile().bytes_allocated
                b_sem += c->sema_alloc.profile().bytes_allocated
                b_scr += c->scratch_alloc.profile().bytes_allocated
                b_str += c->string_alloc.profile().bytes_allocated
                cg_held += c->codegen_alloc.capacity()
                cg_all += c->codegen_alloc.profile().bytes_allocated
                var one = c->mem_profile().0
                if one > top_b {
                    top_b   = one
                    top_fid = fid
                }
            }

            var mb: usize = 1024 * 1024
            io::eprintln(
                f"[stats] mem: by arena MB: pp {b_pp / mb} index {b_ix / mb} ast {b_ast / mb} sema {b_sem / mb} scratch {b_scr / mb} string {b_str / mb}",
            )

            io::eprintln(
                f"[stats] mem: codegen arenas:      {cg_held} B held of {cg_all} B allocated",
            )

            io::eprintln(
                f"[stats] mem: largest TU: {self._ci->sm()->get_filename(top_fid)} {top_b / mb} MB",
            )
        }

        if self._ci->headers() != &null {
            var hsets: [unsafe *HeaderSet]
            unwrap!(self._ci->headers())->all(&hsets)
            var live:   usize = 0
            var hbytes: usize = 0
            for var hs: unsafe *HeaderSet in hsets {
                var b = hs->ast_bytes()
                if b > 0 {
                    live += 1
                    hbytes += b
                }
            }

            io::eprintln(
                f"[stats] mem: header sets:        {live} of {hsets.size()} live, clang AST {hbytes / (1024*1024)} MB",
            )

            var m_buf: usize = 0
            var m_map: usize = 0
            var m_sm:  usize = 0
            var m_pp:  usize = 0
            for var hs: unsafe *HeaderSet in hsets {
                hs->other_bytes(&m_buf, &m_map, &m_sm, &m_pp)
            }

            var mb: usize = 1024 * 1024
            io::eprintln(
                f"[stats] mem: header sets other:  file buffers heap {m_buf / mb} MB mmap {m_map / mb} MB, SM tables {m_sm / mb} MB, PP {m_pp / mb} MB",
            )
        }
    }

    /// --print-stats: the re-export fixpoint rounds the import cycles ran,
    /// summed over their TUs (one per TU per round of the group's I). Only
    /// when a cycle ran one: the count is what shows a group resumed past
    /// I being refolded again, which no output of the check does.
    priv fn _dump_refold_stats(self) {
        if !self._ci->invocation()->frontend.print_stats {
            return
        }

        var n: u64 = 0
        for var fid: u32 in self._fids {
            var *ctx? = self._global_scope->get_context(fid)
            if ctx != &null {
                n += (ctx->refold_rounds as u64)
            }
        }

        if n > 0 {
            io::eprintln(f"[stats] import-cycle refolds: {n}")
        }
    }

    /// --print-stats: what -finfer-purity found over the whole build.
    priv fn _dump_purity_stats(self) {
        if !self._ci->invocation()->frontend.print_stats {
            return
        }

        if self._ci->invocation()->lang.infer_purity != 1 {
            return
        }

        io::eprintln(
            f"[stats] purity inferred: const {purity_inferred_const()->load()}, pure {purity_inferred_pure()->load()}",
        )

        io::eprintln(
            f"[stats] purity not proven to return: loop {purity_unproven_loop()->load()}, call {purity_unproven_call()->load()}",
        )

        io::eprintln(
            f"[stats] purity kept from the optimizer, the function can crash: {purity_can_crash()->load()}",
        )
    }
}

/// Marks one parse task's fid as done when the task ends, however it ends,
/// so the flusher never waits on a task that threw.
pub class PublishOnExit {
    priv var _d: *kairo::std::Atomic<bool>

    fn PublishOnExit(self, d: *kairo::std::Atomic<bool>) {
        self._d = d
    }

    @copy fn PublishOnExit(self, const other: Self) = delete

    /// notify_all after the store: the waiters (the flusher, the driver in
    /// _sema_parallel) park on the flag with atomic wait instead of spinning
    /// on sched_yield (~42k yields per whole-tree check). Without a
    /// waiter the notify is one atomic load on libc++'s waiter count.
    fn op finally (self) {
        self._d->store(true, cxx::std::memory_order_release)
        self._d->notify_all()
    }
}

/// Group `g`'s instantiation rank: reserve_ranks gave the run `base`
/// and one counter value per group above it, and the value sits in the
/// high word. Spelled once because `base + g + 1 << 32` shifts the sum
/// only by C's precedence. g == the group count is the run's floor.
fn group_rank(base: u64, g: u64) -> u64 {
    return (base + g + 1) << 32
}

/// The registry's ordering key for the calling thread, narrowed to
/// one step of its group's schedule: `code` the step (1 I, 2 the re-export
/// refold, 3 E, 4 V, 5 N, 6 T's pre-pass, 7 T, 8 the typed checks and
/// Conformance, 9 the panic-set barrier, 10 the late part), `member` the
/// TU's place in the group. A one-thread run does the steps in this order,
/// so requests key as it makes them even when an import cycle's typed
/// checks run on a worker and their Conformance later on the driver.
fn sema_sub(code: u64, member: usize) {
    var unsafe *rp = sema_mint_rank()
    if *rp == u64::MAX {
        return
    }

    var base = *rp & 0xFFFFFFFF00000000
    *rp = base | code << 16 | (member as u64)
}

/// An import cycle's TUs, to Typed in LOCKSTEP, one phase at a time across
/// the group: each phase of one reads what the same phase of the other
/// produced (I folds the other's surface, X calls functions whose parameter
/// types the other's T resolved), and with no order in which every import
/// is finished first, run one TU to Typed ahead of the other and its calls
/// into the other see unresolved types. A TU that stops in a phase (a hard
/// stop in I/N/T) goes no further; the others carry on, as an acyclic
/// importer of it would. Re-entrant: phases a TU finished are skipped.
///
/// `front`: the parallel driver's worker part. The TUs were split
/// at Conformance, and the run stops, returning false, before a phase that
/// would read another group's late Sema (see SemaSlot::run_front); the
/// driver then continues the group in order.
fn sema_lockstep(sems: *[unsafe *Sema], front: bool) -> bool {
    var n                   = sems->size()
    var phases: [SemaPhase]
    phases.push(SemaPhase::ImportsResolved)
    phases.push(SemaPhase::Expanded)
    phases.push(SemaPhase::Verified)
    phases.push(SemaPhase::NamesResolved)
    phases.push(SemaPhase::TypesResolved)
    phases.push(SemaPhase::Typed)
    var codes: [u64]
    codes.push(1)
    codes.push(3)
    codes.push(4)
    codes.push(5)
    codes.push(7)
    codes.push(8)
    // Whether THIS call ran I on a TU of the group. Only then is there a
    // re-export fixpoint to reach: a group resumed past I (the driver
    // continuing a front a worker ran) finished it there, and a round now
    // would find nothing new, yet still take every overlay Frozen ->
    // Refolding -> Frozen while TUs of later groups, on workers, read
    // them.
    var ran_i = false
    for var p: usize = 0; p < phases.size(); ++p {
        if front && phases[p] == SemaPhase::Verified {
            for var i: usize = 0; i < n; ++i {
                var unsafe *si = (*sems)[i]
                if !si->stopped() && si->sc.eval_branches.pending() > 0 {
                    return false
                }
            }
        }

        if front && phases[p] == SemaPhase::TypesResolved {
            for var i: usize = 0; i < n; ++i {
                var unsafe *si = (*sems)[i]
                if !si->stopped() && _defines_foreign_members(si->sc.tu, *sems) {
                    return false
                }
            }
        }

        // T before any ChainBinding of the group: binding walks the
        // other TUs' records through edges their T resolves.
        if phases[p] == SemaPhase::TypesResolved {
            for var i: usize = 0; i < n; ++i {
                var unsafe *si = (*sems)[i]
                if si->stopped() {
                    continue
                }

                sema_sub(6, i)
                if si->sc.phase == SemaPhase::NamesResolved {
                    si->resolve_types_pre()
                }
            }
        }

        // Every member's bodies typed before any member's checks that read
        // the body of what a call names (Sema::type_bodies).
        if phases[p] == SemaPhase::Typed && n > 1 {
            for var i: usize = 0; i < n; ++i {
                var unsafe *si = (*sems)[i]
                if si->stopped() || si->sc.phase != SemaPhase::TypesResolved {
                    continue
                }

                sema_sub(8, i)
                si->type_bodies()
            }
        }

        // Every member's typed checks before any member's Conformance, as
        // a front on a worker runs them: Conformance walks live instances'
        // bodies, which may sit in another member, and a body whose typed
        // checks have not run yet has no uses to walk. One TU at a time, the
        // reach (and every plan and object key that holds it) would follow
        // the member order, which follows the root's import list.
        if !front && phases[p] == SemaPhase::Typed && n > 1 {
            for var i: usize = 0; i < n; ++i {
                var unsafe *si = (*sems)[i]
                if si->stopped()
                    || (si->sc.phase as u8) >= (SemaPhase::Typed as u8)
                    || si->checks_front_done() {
                    continue
                }

                sema_sub(8, i)
                si->split_conformance = true
                si->run_to(SemaPhase::Typed)
                si->split_conformance = false
            }
        }

        for var i: usize = 0; i < n; ++i {
            var unsafe *si = (*sems)[i]
            // A hard stop is final (run_to refuses a stopped TU, whose
            // phase still names the stage that stopped). A TU that merely has
            // errors goes on, as it would outside a cycle: run_to's result is
            // false for both, so it is not what this asks. Stopping such a TU
            // in N, before T, would leave its importers' calls into it on
            // unresolved parameter types.
            if si->stopped() {
                continue
            }

            if (si->sc.phase as u8) >= (phases[p] as u8) {
                continue
            }

            sema_sub(codes[p], i)
            si->run_to(phases[p])
            if phases[p] == SemaPhase::ImportsResolved {
                ran_i = true
            }
        }

        // A front that met a once-per-build report in T stops after T: the
        // driver claims it, and whichever TU it lands in may then stop
        // there (FrontendAction::_settle_once).
        if front && phases[p] == SemaPhase::TypesResolved && n > 0 {
            var unsafe *log = (*sems)[0]->sc.once_log
            if log != &null && log->size() > 0 {
                return false
            }
        }

        // Re-exports across the cycle, to a fixpoint: the TU that
        // ran I first folded its sources' re-exports from overlays
        // the others had not built yet (ImportResolution::
        // refold_reexports). Bounded: each round that continues
        // added a target, and the targets are finite.
        if phases[p] == SemaPhase::ImportsResolved && ran_i {
            sema_sub(2, 0)
            var grew = true
            while grew {
                grew = false
                for var i: usize = 0; i < n; ++i {
                    if (*sems)[i]->stopped() {
                        continue
                    }

                    // The one stage the driver runs on a TU's behalf outside
                    // Sema::run_to, so the one place it names the reader.
                    var _deps = DepLogScope(unwrap!((*sems)[i]->sc.tu)->dep_log)
                    if ImportResolution(&(*sems)[i]->sc).refold_reexports() {
                        grew = true
                    }
                }
            }
        }
    }

    return true
}

/// The pool group of the parallel Sema fronts; 15 is free (parse
/// uses 5 and 6, the Clang groups 9 to 13, the emptiness checks 14).
pub
const SEMA_GROUP: u8 = 15

/// One import group's Semas while the parallel Sema driver holds them
/// (`FrontendAction::_sema_parallel`). A group runs its "front"
/// (every stage up to the typed checks before ConformanceChecking, in
/// lockstep for an import cycle) on whichever thread claims it first, a
/// pool worker or the driver, and the rest of its Sema on the driver
/// thread in import order.
pub class SemaSlot {
    pub var sems:    [unsafe *Sema]
    pub var members: [u32]
    /// The group's place in the order a one-thread run uses, and its
    /// InstantiationRegistry request counter (sema_mint_rank /
    /// sema_mint_counter): what keeps the registry's worklist and homes in the
    /// one-thread run's order, whichever thread mints first.
    pub var rank:    u64  = 0
    pub var counter: u64  = 0
    pub var front:   bool = false ///< its front may run on a worker.
    /// The front stopped early on purpose (see run_front); the driver runs
    /// the rest of the TU's Sema, in order, like a barrier group's.
    pub var partial: bool                     = false
    pub var queued:  bool                     = false ///< handed to the pool (or run by the driver).
    pub var claim:   kairo::std::Atomic<u32>  = kairo::std::Atomic<u32>(0)
    pub var done:    kairo::std::Atomic<bool> = kairo::std::Atomic<bool>(false)
    /// The once-per-build reports the front met, in the order it met them
    /// (SemaContext::once_log; one thread runs a front, so this is the
    /// one-thread order within the group). The driver claims them at the
    /// group's turn (FrontendAction::_settle_once).
    pub var once: [OnceMention]

    fn SemaSlot(self) { }

    /// Run the front unless another thread already took it. Both the pool
    /// task and the driver call this; the claim makes it run once.
    fn run_front(self) {
        var expected: u32 = 0
        if !self.claim.compare_exchange_strong(&expected, 1) {
            return
        }

        var publish = PublishOnExit(&self.done)
        self.enter()
        {
            var        _ts  = TimeRegion("Sema")
            var unsafe *sem = self.sems[0]
            sem->split_conformance = true
            for var i: usize = 0; i < self.sems.size(); ++i {
                self.sems[i]->sc.once_log   = unsafe &self.once
                self.sems[i]->sc.ext_stable = true
            }

            sema_sub(0, 0)
            // Two facts only show after a stage, and each makes what follows
            // read another TU's late Sema, so the rest waits for the driver,
            // where every earlier group has finished as in a one-thread run:
            //  - an `eval if` on a type fact, deferred by E, is decided in
            //    T from layouts (EnumLayoutQuery) that other TUs' lowerings
            //    fill (a `T?`'s);
            //  - an out-of-line definition of another file's member, which
            //    RedeclMerge (T) splices into that file's redeclaration ring.
            // A hard stop leaves split_conformance set and the typed checks
            // not run, which is how _sema_finish knows not to continue it.
            if self.sems.size() > 1 {
                // An import cycle: the same stops, phase by phase across
                // the group (sema_lockstep).
                for var i: usize = 0; i < self.sems.size(); ++i {
                    self.sems[i]->split_conformance = true
                }

                if !sema_lockstep(&self.sems, true) {
                    self.partial = true
                }
            } else {
                sem->run_to(SemaPhase::Expanded)
                if !sem->stopped() && sem->sc.eval_branches.pending() > 0 {
                    self.partial = true
                }

                if !sem->stopped() && !self.partial {
                    sem->run_to(SemaPhase::NamesResolved)
                    if !sem->stopped() && _defines_foreign_members(sem->sc.tu, self.sems) {
                        self.partial = true
                    }
                }

                // A once-per-build report T met waits for the driver, and
                // a claimed one stops the TU after T (_settle_once): the
                // typed checks wait with it.
                if !sem->stopped() && !self.partial {
                    sem->run_to(SemaPhase::TypesResolved)
                    if !sem->stopped() && self.once.size() > 0 {
                        self.partial = true
                    }
                }

                if !sem->stopped() && !self.partial {
                    sem->run_to(SemaPhase::Typed)
                }

                if self.partial {
                    sem->split_conformance = false
                }
            }
        }

        Self::leave()
    }

    /// Mint as this group on the calling thread (InstantiationRegistry).
    fn enter(self) {
        *sema_mint_rank()    = self.rank
        *sema_mint_counter() = unsafe &self.counter
    }

    static fn leave() {
        *sema_mint_rank()    = u64::MAX
        *sema_mint_counter() = &null
    }
}

/// Min-heap of positions, for _import_order's sweep.
priv class PosHeap {
    priv var _a: [usize]

    fn PosHeap(self) { }

    fn empty(self) -> bool {
        return self._a.size() == 0
    }

    fn push(self, v: usize) {
        self._a.push(v)
        var i = self._a.size() - 1
        while i > 0 {
            var up = (i - 1) / 2
            if self._a[up] <= self._a[i] {
                break
            }

            var t = self._a[up]
            self._a[up] = self._a[i]
            self._a[i]  = t
            i           = up
        }
    }

    fn pop(self) -> usize {
        var top  = self._a[0]
        var last = self._a.remove(self._a.size() - 1)
        var n    = self._a.size()
        if n > 0 {
            self._a[0] = last
            var i: usize = 0
            while true {
                var l = 2 * i + 1
                var m = i
                if l < n && self._a[l] < self._a[m] {
                    m = l
                }

                if l + 1 < n && self._a[l + 1] < self._a[m] {
                    m = l + 1
                }

                if m == i {
                    break
                }

                var t = self._a[m]
                self._a[m] = self._a[i]
                self._a[i] = t
                i          = m
            }
        }

        return top
    }
}

/// The import graph of one action cut into the groups the sema loop runs
/// together: its strongly connected components, each placed after every
/// component it imports, in the order the loop already used (`order`,
/// _import_order) wherever that order holds. With no import cycle every
/// component is one fid and the groups are `order` itself.
pub class ImportGroups {
    pub var  fids:    [u32] ///< every fid, group by group.
    pub var  starts:  [usize] ///< group g is fids[starts[g] .. starts[g + 1]).
    priv var _order:  [u32]
    priv var _adj:    [usize] ///< the imports of order[i], as indices: _adj[_adj_at[i] .. _adj_at[i + 1]).
    priv var _adj_at: [usize]
    priv var _comp:   [usize] ///< order[i]'s component (strong_components).
    priv var _of:     [[usize]] ///< the members of component c, ascending, at _of[c].
    priv var _done:   [u8]

    fn ImportGroups(self) { }

    fn build(self, const order: [u32], gs: *GlobalDisambigTable) {
        var n = order.size()
        self._order = order.copy()
        // Index by fid, WIDENED: an edge's target can be u32(-1), DenseMap's
        // empty key (_import_order has the same note).
        var at = llvm::DenseMap<u64, u64>()
        for var i: usize = 0; i < n; ++i {
            at[(order)[i] as u64] = (i as u64)
        }

        for var i: usize = 0; i < n; ++i {
            self._adj_at.push(self._adj.size())
            var *ctx?                   = gs->get_context((order)[i])
            var tu:   *TranslationUnit? = null
            if ctx != &null {
                tu = ctx->tu
            }

            if tu == &null {
                continue
            }

            for var j: usize = 0; j < tu->import_edges.size(); ++j {
                var *e = tu->import_edges.get(j)
                if is_null_addr(e) {
                    continue
                }

                var it = at.find(e->target_fid as u64)
                if it == at.end() {
                    continue
                }

                var k = (it->second as usize)
                if k != i {
                    self._adj.push(k)
                }
            }
        }

        self._adj_at.push(self._adj.size())

        self._comp = strong_components(self._adj_at, self._adj)
        for var i: usize = 0; i < n; ++i {
            self._of.push([])
        }

        for var i: usize = 0; i < n; ++i {
            self._of[self._comp[i]].push(i)
        }

        for var i: usize = 0; i < n; ++i {
            self._done.push(0)
        }

        for var i: usize = 0; i < n; ++i {
            self._place(i)
        }

        self.starts.push(self.fids.size())
    }

    /// Place `i`'s component after every component it imports. Its members
    /// are marked first: no import of another component can lead back into
    /// this one (it would be in it), so the recursion ends.
    priv fn _place(self, i: usize) {
        if self._done[i] != 0 {
            return
        }

        var members = self._of[self._comp[i]].copy()
        for var m: usize = 0; m < members.size(); ++m {
            self._done[members[m]] = 1
        }

        for var m: usize = 0; m < members.size(); ++m {
            var v = members[m]
            for var a: usize = (self._adj_at[(v)]); a < (self._adj_at[v + 1]); ++a {
                var w = self._adj[a]
                if self._comp[w] != self._comp[i] {
                    self._place(w)
                }
            }
        }

        self.starts.push(self.fids.size())
        for var m: usize = 0; m < members.size(); ++m {
            self.fids.push(self._order[members[m]])
        }
    }
}

/// `tu` defines, out of line, a member of a type declared in a file
/// outside its import group (N attached it there: `semantic_dc`).
priv fn _defines_foreign_members(tu: *TranslationUnit?, const group: [unsafe *Sema]) -> bool {
    if tu == &null {
        return false
    }

    for var i: usize = 0; i < tu->out_of_line.size(); ++i {
        var *d = *tu->out_of_line.get(i)
        if is_null_addr(d) || d->semantic_dc == &null {
            continue
        }

        var *home? = tu_of(d->semantic_dc)
        var inside = false
        for var k: usize = 0; k < group.size(); ++k {
            if (group)[k]->sc.tu == home {
                inside = true
            }
        }

        if !inside {
            return true
        }
    }

    return false
}

/// `dc` or a type or module scope under it declares an explicit or partial
/// specialization, which the registry matches against every use whether
/// the user imports it or not (TypeResolution::_register_specs_in walks the
/// same scopes), or an extension, which every TU's member lookup indexes
/// the same way: such a TU's Sema must not overlap any other's.
/// _declares_specs for a live check's refresh set: true for an explicit or
/// partial specialization (the registry's tables match every use in the
/// build and hold the declaration), while an extension is not a reason to
/// refuse: it is collected into `exts`, and the file of the record it
/// extends joins the set (FrontendAction::refresh_extends).
priv fn _refresh_specs(dc: *DeclContext?, exts: *[*Decl]) -> bool {
    if dc == &null {
        return false
    }

    var found = false
    for var i: usize = 0; i < dc->dc_decls.size(); ++i {
        var *d = *dc->dc_decls.get(i)
        if !is_null_addr(d) && _decl_refresh_specs(d, exts) {
            found = true
        }
    }

    return found
}

priv fn _decl_refresh_specs(d: *Decl, exts: *[*Decl]) -> bool {
    if isa<Declarations::VisibilityGroupDecl>(d) {
        var *g    = cast<Declarations::VisibilityGroupDecl>(d)
        var found = false
        for var i: usize = 0; i < g->members.size(); ++i {
            if !is_null_addr(g->members[i]) && _decl_refresh_specs(g->members[i], exts) {
                found = true
            }
        }

        return found
    }

    if isa<Declarations::EvalBlockDecl>(d) {
        var *b    = cast<Declarations::EvalBlockDecl>(d)
        var found = false
        for var i: usize = 0; i < b->body.size(); ++i {
            if !is_null_addr(b->body[i]) && _decl_refresh_specs(b->body[i], exts) {
                found = true
            }
        }

        return found
    }

    if isa<Declarations::ModuleDecl>(d) {
        return _refresh_specs(dc_of(d), exts)
    }

    if isa<Declarations::ExtensionDecl>(d) {
        exts->push(d)
        return false
    }

    var k = decl_spec_kind(d)
    if k == Declarations::SpecKind::Explicit || k == Declarations::SpecKind::Partial {
        return true
    }

    var *child? = dc_of(d)
    if child != &null && child->is_type_scope() {
        return _refresh_specs(child, exts)
    }

    return false
}

/// DeclId -> the interface hashes under it (joined), from `f`'s plan
/// lines (`id, scope, name, I, ...`), added to `at` / `vals`.
priv fn _fid_in(set: *[u32], fid: u32) -> bool {
    for var i: usize = 0; i < set->size(); ++i {
        if (*set)[i] == fid {
            return true
        }
    }

    return false
}

priv fn _facts_hashes(f: *FileFacts, at: *llvm::StringMap<u32>, vals: *[string]) {
    for var k: usize = 0; k < f->plain_decls.size(); ++k {
        var l            = f->plain_decls[k].copy()
        var cut: [usize]
        for var c: usize = 0; c < l.size() && cut.size() < 4; ++c {
            if l.data()[c] == ('\t' as u8) {
                cut.push(c)
            }
        }

        if cut.size() < 4 {
            continue
        }

        var id = l[0..cut[0]].copy()
        var ih = l[cut[2] + 1..cut[3]].copy()
        var it = at->find(kairo::sref(id))
        if it == at->end() {
            at->try_emplace(kairo::sref(id), vals->size() as u32)
            vals->push(ih.copy())
        } else {
            (*vals)[it->second as usize] = (*vals)[it->second as usize].copy() + "," + ih
        }
    }
}

priv fn _declares_specs(dc: *DeclContext?) -> bool {
    if dc == &null {
        return false
    }

    var type_body = dc->is_type_scope()
    for var i: usize = 0; i < dc->dc_decls.size(); ++i {
        var *d = *dc->dc_decls.get(i)
        if is_null_addr(d) {
            continue
        }

        if type_body && isa<Declarations::VisibilityGroupDecl>(d) {
            continue
        }

        if _decl_declares_specs(d) {
            return true
        }
    }

    return false
}

/// _declares_specs of the declarations in `tu`'s file-scope `eval if`
/// branches, every branch: they reach dc_decls only when EvalIfFolding
/// hoists the taken one, after the TUs are grouped.
priv fn _eval_ifs_declare_specs(tu: *TranslationUnit) -> bool {
    var *prog? = tu->program
    if prog == &null {
        return false
    }

    for var i: usize = 0; i < prog->items.size(); ++i {
        var *item = prog->items.get(i)
        if !is_null_addr(item)
            && item->get_kind() == TopLevelKind::Stmt
            && _eval_stmt_declares_specs(item->as_stmt()) {
            return true
        }
    }

    return false
}

priv fn _eval_stmt_declares_specs(s: *Stmt?) -> bool {
    var ds: [*Decl]
    eval_stmt_decls(s, &ds)
    for var i: usize = 0; i < ds.size(); ++i {
        if _decl_declares_specs(ds[i]) {
            return true
        }
    }

    return false
}

priv fn _decl_declares_specs(d: *Decl) -> bool {
    if isa<Declarations::VisibilityGroupDecl>(d) {
        var *g = cast<Declarations::VisibilityGroupDecl>(d)
        for var i: usize = 0; i < g->members.size(); ++i {
            if _decl_declares_specs(g->members[i]) {
                return true
            }
        }

        return false
    }

    if isa<Declarations::EvalBlockDecl>(d) {
        var *b = cast<Declarations::EvalBlockDecl>(d)
        for var i: usize = 0; i < b->body.size(); ++i {
            if _decl_declares_specs(b->body[i]) {
                return true
            }
        }

        return _eval_stmt_declares_specs(b->stmt)
    }

    if isa<Declarations::ModuleDecl>(d) {
        return _declares_specs(dc_of(d))
    }

    // An extension is in every TU's index whether the TU imports it or not
    // (MemberLookup::index_extensions), from the moment its own T resolves
    // its target: one Sema running beside it would see it or not by timing.
    if isa<Declarations::ExtensionDecl>(d) {
        return true
    }

    var k = decl_spec_kind(d)
    if k == Declarations::SpecKind::Explicit || k == Declarations::SpecKind::Partial {
        return true
    }

    var *child? = dc_of(d)
    if child != &null && child->is_type_scope() {
        return _declares_specs(child)
    }

    return false
}

/// What became of an object the store was offered (_codegen's post-pass)
enum StoreStep {
    Skipped, ///< not one the store takes
    NoBytes, ///< its findings could not be written down
    Failed,
    Stored,
}

/// The interface PCH's threshold in auto mode: the Kairo bytes of one
/// flavour's TUs below which the whole streams are cheaper (_codegen).
pub
const IFACE_PCH_MIN_BYTES: usize = 1048576

/// Speller::interface_flavour of a toolchain library TU (builtin, std, os).
const LIBRARY_FLAVOUR: u8 = 1
/// The flavour of a line object (CodegenJob::line_role): it compiles under no
/// interface PCH.
const LINE_FLAVOUR: u8 = 2

priv fn _overlay_kind_str(k: OverlayTargetKind) -> string {
    if k == OverlayTargetKind::FunctionSet {
        return "fn-set"
    }

    if k == OverlayTargetKind::Type {
        return "type"
    }

    if k == OverlayTargetKind::ModuleHandle {
        return "module"
    }

    return "?"
}

priv fn _overlay_vis_str(v: OverlayVisibility) -> string {
    if v == OverlayVisibility::Public {
        return "pub"
    }

    if v == OverlayVisibility::Protected {
        return "prot"
    }

    if v == OverlayVisibility::Private {
        return "priv"
    }

    return "?"
}

priv fn _json_bool(b: bool) -> string {
    return if (b) => ("true") else => "false"
}

/// `imp` brings header `fid` in as `origin` does: phase I folds a header once,
/// under the first bare ffi import that reaches it, unless a later one
/// re-exports it (ImportResolution::_resolve_ffi).
priv fn _also_brings(imp:    *Declarations::ImportDecl?,
                     origin: *Declarations::ImportDecl,
                     fid:    u32) -> bool {
    if imp == &null || !origin->has_ffi_linkage() || origin->has_alias {
        return false
    }

    return imp->has_ffi_linkage()
        && !imp->has_alias
        && !imp->block_scoped
        && !imp->is_public()
        && !imp->is_protected()
        && fid in imp->ffi_closure_fids
}

/// The anchor an import path was written with: "" (the search roots),
/// "self" or "module". The JSON's `path` never carries it, so a tool that
/// rewrites imports has to put it back.
priv fn _import_anchor(imp: *Declarations::ImportDecl) -> string {
    if imp->import_kind == Declarations::ImportKind::SelfRelative {
        return "self"
    }

    if imp->import_kind == Declarations::ImportKind::ModuleRelative {
        return "module"
    }

    return ""
}

/// Disambiguating suffix for a type-decl scope header. Overloaded/specialized
/// types (e.g. `class <T> Box`, `class <> Box<i32>`, `class <> Box<[T]>`) all
/// share the bare name `Box`, so three `scope <tu>::Box` headers are
/// indistinguishable in the dump. Append the specialization args (`<i32>`) or,
/// for a generic primary, the parameter list (`<T>`), rendered through the
/// same type/token printers the AST dump uses. Non-generic decls get "".
priv fn _sym_spec_suffix(ctx:                  *ASTContext,
                         opts:                 PrintOptions,
                         spec_kind:            Declarations::SpecKind,
                         const spec_args:      FrozenList<*Type>,
                         const generic_params: FrozenList<*Declarations::GenericParamDecl>) -> string {
    // Specialization: render the post-name `<...>` argument pattern.
    if spec_kind == Declarations::SpecKind::Explicit
        || spec_kind == Declarations::SpecKind::Partial {
        var s: string = "<"
        for var i: usize = 0; i < spec_args.size(); ++i {
            if i > 0 {
                s += ", "
            }

            if !is_null_addr(spec_args[i]) {
                s += TypePrinter::print(spec_args[i], ctx, opts)
            }
        }

        s += ">"
        return s
    }

    // Generic primary: render the parameter names.
    if !generic_params.is_empty() {
        var s: string = "<"
        for var i: usize = 0; i < generic_params.size(); ++i {
            if i > 0 {
                s += ", "
            }

            if !is_null_addr(generic_params[i]) {
                s += ctx->get_spelling(generic_params[i]->name)
            }
        }

        s += ">"
        return s
    }

    return ""
}
