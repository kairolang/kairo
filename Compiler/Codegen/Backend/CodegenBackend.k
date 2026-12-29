/// --- The Kairo Project ------------- Codegen/Backend/CodegenBackend.k --- ///
///
/// The codegen DRIVER: entry point, stage schedule, state. Zero
/// emission logic. Mirrors Sema.k's discipline exactly: every time
/// an emit_* helper wants to land here, it is an emitter (own file
/// under Emit/, borrows *CodegenContext, writes to TokenSink)
/// never a method on this class.
///
///   Import rule (the anti-rot law of this layer):
///     - Backend/ is the ONLY directory that imports emitters: this file
///       (an object), EmitHeader.k (a header) and IncludeEmitter.k (the
///       tokens of `#include "foo.k"`), each running a plan into a sink.
///     - Emitters import CodegenContext, never a Backend/ file. They reach
///       the sink through cg->sink.
///     - Emitters write to an EmitSink (Sink/EmitSink.k), never to a
///       concrete sink. The sink files are Sink/EmitSink.k (the interface),
///       Sink/TokenSink.k (clang tokens, the real build) and Sink/TextSink.k
///       (C++ text). This file uses only TokenSink; TextSink's callers are
///       the driver's --print-cxx dump and EmitCXXHeader, both of which run
///       in sema and need no clang.
///     - Only Backend/ and Sink/ may import clang headers. An
///       `ffi "c++" import "clang/..."` appearing in Emit/ is a
///       layer-fusion bug, full stop. Emitters name clang::tok kinds in
///       calls to the sink but import no clang header: they see the enum
///       transitively, which is the one clang detail the emit layer is
///       allowed to know.
///
///   Codegen owns NO intermediate representation. Sema's Lower/ stage
///   produces the codegen-shaped tree; the only structure built here is the
///   EmitPlan (C++-legal decl order + fwd-decl set). For a
///   single function it is the identity transform.
///
///   Poisoned nodes reaching this layer are a sema gate failure: assert,
///   never diagnose. "One error, one home": codegen is not a home.
///
///   Phase: DRIVER
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "clang/Frontend/FrontendOptions.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Lex/PreprocessorOptions.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/VirtualFileSystem.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Optimize/PassBridge.hh"
ffi "c++" import "Optimize/LineSplit.hh"
ffi "c++" import "Native/ClangLineScan.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"

import API::FS::LinkFS
import AST::AttrFacts::AttrFacts
import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::Node::Base::Decl
import AST::Node::Casting::dyn_cast
import AST::Node::Declarations::ImportDecl
import AST::VisibilityFacts::is_library_tu
import Codegen::Backend::CodegenAction::{
    EmitKind,
    KairoEmitAsm,
    KairoEmitLLVMBC,
    KairoEmitLLVMIR,
    KairoEmitObj,
    KairoInject,
    TokenFiller,
}
import Codegen::Backend::IncludeEmitter::IncludedDecls
import Codegen::Backend::InterfacePCH::InterfacePCH
import Codegen::Backend::SemaAgreeReport::{
    AgreeFinding,
    agree_add,
}
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
    LINE_COMPANION,
    LINE_KEYED,
    LINE_OBJECT,
    line_own_marker,
}
import Codegen::CodegenICE::codegen_ice
import Codegen::Debug::NameMap::DebugNameIndex
// Backend/ is the ONLY directory that imports emitters (see header).
import Codegen::Emit::EmitIR::{
    EmitIR,
    tu_start_range,
}
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    PlanEntry,
    PlanLease,
    PlanMode,
    PlanTier,
}
import Codegen::Sink::HashSink::HashSink
import Codegen::Sink::TokenSink::TokenSink
import Codegen::Sink::TokenStreamPrinter::{
    PrintedStreams,
    TokenStreamPrinter,
}
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::ClangDiagAdapter::ClangDiagAdapter
import Diagnostic::Code::DiagCode
import Diagnostic::Diagnostic::Diagnostic
import Diagnostic::Registry::DiagID
import Interop::Clang::ClangBackend::{
    ClangBackend,
    CodegenMounts,
    lto_bitcode,
}
import Interop::Clang::ClangInstance::{
    add_feature_words,
    setup_diagnostics,
}
import Interop::Clang::ClangLocMap::ClangLocMap
import Interop::Clang::CodegenPCH::CodegenPCH
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::Subtarget::{
    TargetFamily,
    feature_words,
    target_family,
}
import Location::SourceManager::FileID
import Location::SourceRange::SourceRange
import Memory::ArenaAllocator::ArenaAllocator
import Native::ClangTime::{
    KClangTimeCapture,
    ktime_clang_begin,
    ktime_clang_end,
}
import Native::ObjCache::objcache_record_block
import Native::Progress::ProgressMeter
import Optimize::AltivecFloat::altivec_float
import Optimize::ContractSplit::contract_split
import Optimize::DebugContext::DebugPassContext
import Optimize::EagerBind::eager_bind
import Optimize::KairoPass::PassPoint
import Optimize::PassRegistry::{
    kairo_pass_runs,
    kairo_passes,
}
import Optimize::SoftFloatCheck::soft_float_check
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Sema::Type::LaneRules::{
    LaneArch,
    lane_key_features,
}
import Support::Ascii::string_from_ref
import Support::FileIO::AtomicFile::publish_bytes
import Support::FileIO::Path::Path
import Support::FileIO::RecordedPaths::RecordedPaths
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Support::TimeReport::{
    TimeRegion,
    time_bill_since,
    time_clock,
}

/// Whether a TU compiled with `inv` names its (empty) main input by a path
/// in the codegen VFS (codegen_main_path) instead of handing clang a
/// memory buffer. A buffer gives the main FileID no FileEntry, and clang's
/// sanitizer paths read that FileEntry unchecked
/// (CodeGenModule::isInNoSanitizeList, for every global and function), so
/// a TU with any sanitizer on needs the file. Without one the buffer stays:
/// a file main input also names the debug-info compile unit after its
/// directory and searches the working directory for the PCH's implicit
/// includes, which only sanitized builds take on.
fn codegen_main_is_file(inv: unsafe *clang::CompilerInvocation) -> bool {
    return !inv->getLangOpts().Sanitize.empty()
}

/// The main input of a TU when codegen_main_is_file: an empty file that
/// CodegenRun::mount puts in the shared in-memory layer, never on disk.
fn codegen_main_path() -> string {
    return f"{HeaderSet::vfs_root()}/codegen/main.cc"
}

/// A library TU's init order: its `@init_priority` globals at their N,
/// every other dynamic initializer at AttrFacts::library_init_priority().
/// Mach-O keeps no priority across objects: there the TU's initializers
/// become rows of one table, run lowest priority first
/// (PassBridge.hh kairo_macho_init_table).
fn library_init_order(m:   unsafe *llvm::Module,
                      f:   unsafe *llvm::Function,
                      ctx: unsafe *void) -> bool {
    return kairo_init_order(
        m,
        AttrFacts::library_init_priority(),
        kairo::sref(AttrFacts::init_priority_tag()),
    )
}

/// A program TU's: only its `@init_priority` globals move; the rest stay at
/// the default and run in link order (FrontendAction::_init_order).
fn program_init_order(m:   unsafe *llvm::Module,
                      f:   unsafe *llvm::Function,
                      ctx: unsafe *void) -> bool {
    return kairo_init_order(m, 0, kairo::sref(AttrFacts::init_priority_tag()))
}

/// The split pass of a line object or companion (Optimize/LineSplit.hh),
/// in the form kairo_register_pass takes: `ctx` is the CodegenJob. A line
/// object's companions compile here, between its front end and its split:
/// they define what its module names, and its split binds to what they define.
fn line_split_pass(m: unsafe *llvm::Module, f: unsafe *llvm::Function, ctx: unsafe *void) -> bool {
    var unsafe *job = unsafe (ctx as unsafe *CodegenJob)
    if job->line_role == LINE_OBJECT {
        job->split->take_names(m)
        if !job->compile_companions() {
            return true
        }
    }

    return kairo::kairo_line_split(m, f, unsafe (job->split as unsafe *void))
}

/// One TU's codegen. Each run() compiles on a CompilerInstance of its
/// own, with a copy of the backend's invocation, the TU's VFS, and the TU's
/// ClangDiagAdapter as the client, so TUs run on several workers at
/// once (CodegenJob) and every clang diagnostic flows into the TU's
/// BufferedDiagSink with Kairo spans.
pub class CodegenBackend derives TokenFiller {
    priv var _be:        *ClangBackend
    priv var _ctx:       *ASTContext
    priv var _kfid:      FileID
    priv var _arena:     *ArenaAllocator
    priv var _ksize:     u32                      = 0
    priv var _print:     u8                       = 0 ///< bit 0: print-ir, bit 1: print-cg
    priv var _path:      string ///< for the printer header
    priv var _sets:      [unsafe *HeaderSet] ///< header sets this TU's graph requested, the implicit PCH's first
    priv var _merged:    *CodegenPCH?             = null ///< all of _sets in one PCH; null or !ok -> per-set path
    priv var _iface:     *InterfacePCH?           = null ///< every TU's interface, chained on _merged; null or !ok -> the whole stream
    priv var _pre:       *EmitPlan?               = null ///< this TU's Preamble plan, run ahead (InterfacePCH::plan_all), or null
    priv var _psym:      *PreprocessorSymbolTable ///< module_base segments -> namespace names
    priv var _instances: *InstantiationRegistry ///< tier 3 of the plan
    // The TU's own clang plumbing (set_clang): never shared with another TU.
    priv var _vfs:     llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>
    priv var _adapter: unsafe *ClangDiagAdapter
    priv var _locmap:  unsafe *ClangLocMap
    /// The incremental cache's record for this TU's object
    /// (ObjectCache::record_text), or "", so the object carries the key it
    /// was built under: a C++ string literal written as the stream's last
    /// item, or for a bitcode object the text run() appends to it.
    priv var _record: string = ""
    /// The Sema agreement pass (Compiler/Spec/SemaAgreement.md): whether a
    /// run of this TU has reported yet (a TU runs once per output kind, and
    /// again without the interface PCH), and the disagreements it found.
    priv var _agree_said:  bool           = false
    priv var _agree_found: [AgreeFinding]
    priv var _saw_time:    bool           = false ///< saw_time
    priv var _unasked:     bool           = false ///< unasked_place
    /// Kairo fids of the header files in _sets outside every include closure
    /// of this file's ffi imports: their strong definitions are another
    /// TU's to emit (defines_from).
    priv var _foreign_hdrs: {u32}
    /// Where what this TU prints goes, and as which TU of the fan-out
    /// (PrintedStreams). Nothing prints without one.
    priv var _streams: *PrintedStreams? = null
    priv var _slot:    usize            = 0
    /// What Kairo's LLVM passes are told about this TU (the pass context,
    /// Optimize/PassBridge.hh): set per run(), read during its action.
    priv var _passes_ctx: DebugPassContext
    /// The instance _execute is running, for fill() to set what only the
    /// plan knows (stack-clash probing for a runtime array).
    priv var _live_ci: unsafe *clang::CompilerInstance = &null
    /// The build's records by backend name, which the debug-info pass
    /// renames from; null when the build emits no debug info.
    priv var _dbg_names: *DebugNameIndex? = null
    /// A line file's object (CodegenJob::line_role): the feature words its
    /// compile adds, "" for the compile line's level; its role; the job its
    /// split pass runs for, null for any other TU; and, for the line object,
    /// where the header code it would run at load is recorded, the job's.
    priv var _words:    string
    priv var _role:     u8                              = 0
    priv var _line_job: *CodegenJob?                    = null
    priv var _scan:     unsafe *kairo::LineLoadFindings = &null

    fn CodegenBackend(self,
                      be:        *ClangBackend,
                      ctx:       *ASTContext,
                      kfid:      FileID,
                      arena:     *ArenaAllocator,
                      ksize:     u32,
                      psym:      *PreprocessorSymbolTable,
                      instances: *InstantiationRegistry) {
        self._be        = be
        self._ctx       = ctx
        self._kfid      = kfid
        self._arena     = arena
        self._ksize     = ksize
        self._psym      = psym
        self._instances = instances
    }

    fn set_print_cg(self, on: u8, path: string) {
        self._print = on
        self._path  = path.copy()
    }

    fn set_printed_streams(self, streams: *PrintedStreams?, slot: usize) {
        self._streams = streams
        self._slot    = slot
    }

    /// Header sets whose PCHs this TU's emission loads. Without a merged
    /// PCH the first becomes the implicit PCH and the rest are re-parsed as
    /// text, so the driver puts the biggest first.
    fn set_header_sets(self, sets: [unsafe *HeaderSet]) {
        self._sets = sets
        // own = the include closures of this file's ffi imports. not
        // tu->header_set: under the shared header set that's the whole
        // build's union, which would make every header this TU's
        var own: {u32}
        var *tu?       = self._ctx->tu
        if tu != &null {
            for var i: usize = 0; i < tu->imports.size(); ++i {
                var **slot = tu->imports.at(i)
                if is_null_addr(slot) {
                    continue
                }

                var *id? = dyn_cast<ImportDecl>(*slot)
                if id == &null || !id->has_ffi_linkage() {
                    continue
                }

                // not the headers a conditional's macro reached: those define
                // nothing for this file, as an #include would not have
                var n = id->ffi_closure_fids.size() - (id->ffi_macro_only as usize)
                for var f: usize = 0; f < n; ++f {
                    own.insert(id->ffi_closure_fids[f])
                }
            }
        }

        for var hs: unsafe *HeaderSet in self._sets {
            for var i: usize = 0; i < hs->files.size(); ++i {
                var k = hs->files[i].kfid
                if k != 0 && !(k in own) {
                    self._foreign_hdrs.insert(k)
                }
            }
        }
    }

    /// C++ puts a header's non-inline definitions in each TU that includes
    /// it, so a header set's are emitted only by the TUs that import it: every
    /// TU loads the whole graph's sets (the merged PCH), and the rest would
    /// define the same symbols again.
    override fn defines_from(self, kfid: FileID) -> bool {
        return !(kfid in self._foreign_hdrs)
    }

    /// The one PCH holding every set (HeaderSetCache::codegen_pch). When it
    /// built, it replaces the per-set path outright.
    fn set_codegen_pch(self, p: *CodegenPCH?) {
        self._merged = p
    }

    /// The build's interface PCH (InterfacePCH). When it built, this TU
    /// loads it instead of the header PCH (it chains on that one) and
    /// writes only what the PCH does not hold.
    fn set_interface_pch(self, p: *InterfacePCH?) {
        self._iface = p
    }

    /// The TU is one object of a `@set_file_target` file (CodegenJob::
    /// line_role): compiled at `job`'s level, written as its role, split by
    /// line_split_pass, and for the line object scanned into its findings.
    fn set_line(self, job: *CodegenJob) {
        self._words    = job->words.copy()
        self._role     = job->line_role
        self._line_job = job
        self._scan     = job->scan
    }

    /// This TU's plan, run ahead of the fan-out, or null to plan in fill().
    fn set_plan(self, p: *EmitPlan?) {
        self._pre = p
    }

    /// The build's debug-name index, or null: the TU's debug info then
    /// keeps the backend's names.
    fn set_debug_names(self, index: *DebugNameIndex?) {
        self._dbg_names = index
    }

    /// The object's cache record (ObjectCache::record_text), or "".
    fn set_record(self, const r: string) {
        self._record = r.copy()
    }

    /// The TU's VFS (ClangBackend::codegen_vfs), diagnostic client and fid
    /// map: its own, never another TU's.
    fn set_clang(self,
                 vfs:     llvm::IntrusiveRefCntPtr<llvm::vfs::FileSystem>,
                 adapter: unsafe *ClangDiagAdapter,
                 locmap:  unsafe *ClangLocMap) {
        self._vfs     = vfs
        self._adapter = adapter
        self._locmap  = locmap
    }

    /// Emitter dispatch over the TU's top-level items.
    override fn fill(self, sink: *TokenSink) -> bool {
        // Runs inside ExecuteAction (BeginSourceFileAction), so this lands
        // under the driver's Clang region beside what clang itself spends.
        var _t = TimeRegion("IRGeneration")

        var *tu? = self._ctx->tu
        if tu == &null {
            return false
        }

        if tu->program == &null {
            return false
        }

        // The plan the interface PCH's stream ran (InterfacePCH::plan_all),
        // when there is one: bound to this TU's sink for the fill, and left
        // as it was found after, since a TU fills once per kind and again
        // without the PCH when clang had something to say (CodegenJob::run).
        var cg_own = CodegenContext(
            self._ctx,
            sink,
            self._psym,
            self._instances,
        )

        var plan_own = EmitPlan(&cg_own, PlanMode::Preamble)
        var *cg      = &cg_own
        var *plan    = &plan_own
        var lease    = PlanLease(self._pre, sink, self._ctx)
        if self._pre != &null {
            cg   = self._pre->cg()
            plan = self._pre
        } else {
            plan_own.require_shared()
            plan_own.run()
            cg_own.advance_phase(CodegenPhase::Planned)
        }

        // read per function as clang generates it, which is after this
        if plan->needs_runtime_array
            && self._live_ci != &null
            && self._be->probes_runtime_arrays() {
            var *cgo = &self._live_ci->getCodeGenOpts()
            cgo->StackClashProtector = (true as u32)
        }

        // Which object of a line file this fill writes; the plan is shared by
        // the line object and its companions, which fill one after another.
        cg->opts.line_role = self._role
        if self._role != 0 {
            cg->opts.line_own = true
        }

        // Under the interface PCH the plan is pruned by its keys, as a kcc
        // include prunes what an earlier one wrote: the PCH's stream ran this
        // very plan, so what is left is tier 3 (this TU's `extern template`s
        // and homes; the PCH writes none), the dynamic static definitions of
        // the records it prunes (pch_defs), and, should the two ever
        // disagree, a stray entry, counted for -v, and harmless where it is
        // new to clang.
        var pch: *IncludedDecls? = null
        if self._iface != &null && self._iface->ok {
            pch = &self._iface->seen
        }

        var strays: usize = 0
        // The records whose definitions the PCH holds: the TU still writes
        // their dynamic statics (InterfaceEmitter::keep_pch_statics).
        var pch_defs: [*Decl?]
        if pch != &null {
            var kept: [PlanEntry]
            for var i: usize = 0; i < plan->entries.size(); ++i {
                var *e = &plan->entries[i]
                if e->tier != PlanTier::Instantiations {
                    if e->eval_item != &null && pch->has_body(e->eval_item) {
                        continue
                    }

                    if pch->has(plan, e) {
                        if e->tier == PlanTier::Definitions
                            && e->scope == &null
                            && e->witness == &null {
                            pch_defs.push(e->decl)
                        }

                        continue
                    }

                    strays += 1
                }

                kept.push(plan->entries[i])
            }

            plan->entries = kept
        }

        // Every declaration, own and foreign, before any body: the item
        // loop below then only ever defines what is already declared. The
        // body emitter is shared: the interface defines the early items
        // through it (EmitPlan::early), and it skips them after.
        var ir = EmitIR(cg)
        ir.plan = plan
        var ie = InterfaceEmitter(cg, plan)
        ie.ir = &ir
        if pch != &null {
            pch->give(&ie)
            ir.pch_bodies = pch->body_set()
            for var i: usize = 0; i < pch_defs.size(); ++i {
                ie.keep_pch_statics(pch_defs[i])
            }
        }

        ie.run()

        // Bodies, driven by the plan: the same order the interface used, so
        // a definition always follows the declaration it matches.
        ir.emit_tu(plan)

        // Home instantiation definitions last: they only instantiate members
        // whose definitions precede them.
        ie.emit_home_instantiations()

        // The cache record, after everything the key hashed (hash_stream
        // writes the same stream without it): one top-level asm whose
        // section the linker drops. Unanchored: it has no Kairo bytes. A
        // bitcode object takes it after the compile (_append_record).
        if !self._record.is_empty() && !lto_bitcode(self._be->invocation()) {
            var fid = self._kfid
            var at  = tu_start_range(self._ctx->sm, fid)
            var lit = self._record.copy()
            sink->unanchored(true)
            sink->keyword(at, clang::tok::kw_asm)
            sink->punct(at, clang::tok::l_paren)
            sink->create_str(at, &lit)
            sink->punct(at, clang::tok::r_paren)
            sink->punct(at, clang::tok::semi)
            sink->unanchored(false)
        }

        sink->eof()
        var n_entries = plan->entries.size()
        if self._pre == &null {
            cg->advance_phase(CodegenPhase::Emitted)
        }

        if pch != &null {
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"codegen tokens: {sink->token_count()} plan entries: {n_entries} in {self._path} (interface PCH; {strays} entries not in it)",
            )
        } else {
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"codegen tokens: {sink->token_count()} plan entries: {n_entries} in {self._path}",
            )
        }

        if self._print != 0 && self._streams != &null {
            // Each bit of _print selects one dump: bit 0 print-ir, bit 1 print-cg.
            var text = ""
            if (self._print & 1) != 0 {
                TokenStreamPrinter::print(sink, self._path, &text)
            }

            if (self._print & 2) != 0 {
                TokenStreamPrinter::print_tokens(sink, self._path, &text)
            }

            self._streams->add(self._slot, text)
        }

        return true
    }

    /// One ExecuteAction for `kind` on a fresh CompilerInstance. Fresh per
    /// run, not one per worker: under the merged PCH a TU's own setup is
    /// about 0.2 ms (measured), and nothing then carries
    /// from one TU to the next: no Reset() of the diagnostic counters, no
    /// -W mappings to reinstall, no PCH or Includes to restore.
    fn run(self, out_obj: string, kind: EmitKind = EmitKind::Obj) -> bool {
        if !self._be->ready() {
            kairo::std::ice_fail("CodegenBackend::run before backend ready")
        }

        if self._adapter == &null || self._locmap == &null {
            kairo::std::ice_fail("CodegenBackend::run before set_clang")
        }

        // Up to ExecuteAction this is the TU's setup, after the action its
        // teardown: rows of their own under --time-passes, or the trace shows
        // them as gaps between TUs (time_clock() is 0 with timing off).
        var t_setup = time_clock()

        // A COPY of the backend's invocation, as for every header set and
        // the merged PCH: the PCH reader rejects one whose options differ.
        var inv = cxx::std::make_shared<clang::CompilerInvocation>(
            *self._be->invocation(),
        )

        // A line object or keyed companion compiles at its level, against
        // that level's PCH (CodegenRun::pch_for).
        add_feature_words(inv.get(), self._words)
        // A companion holds no body of the file's own (Speller::
        // line_body_elided), so nothing in it uses the bodies the line
        // object calls: every definition its stream and the program's
        // headers hold is emitted, and the split keeps those the line object
        // reaches. Benign to the PCH check.
        if self._role == LINE_COMPANION || self._role == LINE_KEYED {
            inv->getLangOpts().EmitAllDecls = 1
        }

        var *cfe = &inv->getFrontendOpts()
        // The object of an LTO build is bitcode (lto_bitcode); --emit's other
        // kinds are written as asked.
        var act_kind = kind
        if kind == EmitKind::Obj && lto_bitcode(inv.get()) {
            act_kind = EmitKind::LLVMBC
        }

        var empty = llvm::MemoryBuffer::getMemBuffer(
            llvm::StringRef(r"", 0),
            kairo::sref(r"<injected>"),
            false,
        )

        cfe->Inputs.clear()
        if codegen_main_is_file(inv.get()) {
            cfe->Inputs.push_back(
                clang::FrontendInputFile(
                    kairo::sref(codegen_main_path()),
                    clang::InputKind(clang::Language::CXX),
                ),
            )
        } else {
            cfe->Inputs.push_back(
                clang::FrontendInputFile(
                    empty->getMemBufferRef(),
                    clang::InputKind(clang::Language::CXX),
                ),
            )
        }

        match act_kind {
            case EmitKind::Asm {
                cfe->ProgramAction = clang::frontend::EmitAssembly
            } case EmitKind::LLVMIR {
                cfe->ProgramAction = clang::frontend::EmitLLVM
            } case EmitKind::LLVMBC {
                cfe->ProgramAction = clang::frontend::EmitBC
            } default {
                cfe->ProgramAction = clang::frontend::EmitObj
            }
        }

        cfe->OutputFile = kairo::std::to_std_string(out_obj)
        // The instance dies with this run: free its AST rather than leak
        // one per TU into a process that compiles many.
        cfe->DisableFree = (false as u32)
        // Three words clang's own driver puts on every release cc1 line and
        // this invocation never had. None
        // changes what an object holds:
        //  - no IR verifier: it re-walks every function before and after
        //    the optimizer, checking clang's codegen, not Kairo's;
        //  - the TU's clang AST is freed once IR generation is done, so the
        //    optimizer and machine code of 24 TUs at once do not run on
        //    top of 24 live ASTs (clang keeps the mangled-name source
        //    locations its backend diagnostics need, CodeGenAction.cpp);
        //  - local IR value names dropped, for an object only: no symbol is
        //    named after one, but .ll text and the `# %bb` comments in .s
        //    are, and the tests read both.
        var *cgo = &inv->getCodeGenOpts()
        // The debug-info compile unit is named after the main input, which
        // is an empty buffer here: clang would name it `<stdin>`. It is the
        // .k file, spelled as its functions' file is. A file main input sits
        // in the codegen VFS, and clang puts a relative name under that
        // directory: there the name is made absolute first.
        var main_file = self._locmap->clang_path(self._kfid)
        if codegen_main_is_file(inv.get()) {
            var dir = string_from_ref(llvm::StringRef(cgo->DebugCompilationDir))
            if dir.is_empty() {
                dir = Path::cwd().path_data.copy()
            }

            main_file = Path::join_str(dir, main_file.copy())
        }

        cgo->MainFileName          = kairo::std::to_std_string(main_file)
        cgo->VerifyModule          = (false as u32)
        cgo->ClearASTBeforeBackend = (true as u32)
        if kind == EmitKind::Obj {
            cgo->DiscardValueNames = (true as u32)
        }

        // An asm file is no input of the LTO link: the pre-link pipeline stops
        // before coroutine cleanup, so selection would meet llvm.coro.* intrinsics.
        if kind == EmitKind::Asm && lto_bitcode(inv.get()) {
            cgo->PrepareForLTO     = (false as u32)
            cgo->PrepareForThinLTO = (false as u32)
        }

        // Kairo's own LLVM passes (Optimize/PassRegistry.k), each at its
        // point in the pipeline, the ones that run at this TU's level. The
        // level is the invocation's, the one clang builds the pipeline for.
        var opt_level  = cgo->OptimizationLevel as i32
        var size_level = cgo->OptimizeSize as i32
        var pass_off   = self._be->kairo_pass_off()
        var passes     = kairo_passes()
        self._passes_ctx = DebugPassContext {
            main_file: main_file.copy(),
            ast:       self._ctx,
            kfid:      self._kfid,
            psym:      self._psym,
            instances: self._instances,
            names:     self._dbg_names,
        }

        var unsafe *pass_ctx = unsafe (&self._passes_ctx as unsafe *void)
        // First of all, before any inliner and at every -O: a line file's
        // objects are split (Optimize/LineSplit.hh). A correctness pass, so
        // outside the registry and never turned off.
        if self._line_job != &null {
            kairo_register_pass(
                &*cgo,
                PassPoint::PipelineStart as u8,
                line_split_pass,
                unsafe (unwrap!(self._line_job) as unsafe *void),
            )
        }

        // clang's own choice of loop unrolling: -f[no-]unroll-loops, or by
        // default from -O2.
        var unroll = cgo->UnrollLoops != 0
        for *p in passes {
            if kairo_pass_runs(*p, opt_level, size_level, pass_off, unroll) {
                kairo_register_pass(&*cgo, (*p).point as u8, (*p).run, pass_ctx)
            }
        }

        // Outside the registry, as the init order below: contraction is
        // semantics, so no --disable-kairo-pass or -O level turns
        // it off. Under `on`, the default or written (the same rule), a
        // file whose code may be built beyond the line's level (`@target`)
        // compiles with the pair kept fusible, and the pass splits it
        // wherever the function does not fuse the type; the default's `off`
        // for a line level that fuses nothing stays for every other file.
        //
        // Where the line's level fuses no type and no `@target` is in the
        // file, Kairo's code has no fusible pair to split, and the ffi
        // headers keep C++'s contraction untouched.
        if self._be->contract_per_function() {
            var line_on = self._be->contract_line_on()
            if self._ctx->target_fns && !line_on {
                inv->getLangOpts().setDefaultFPContractMode(
                    clang::LangOptions::FPModeKind::FPM_On,
                )
            }

            if self._ctx->target_fns || line_on {
                kairo_register_pass(
                    &*cgo,
                    PassPoint::PipelineStart as u8,
                    contract_split,
                    &null,
                )
            }
        }

        // Outside the registry as well: where a subnormal f32 goes is
        // semantics. -O0 vectorizes nothing.
        if opt_level > 0
            && target_family(self._ctx->ci->target.effective_triple) == TargetFamily::Ppc {
            kairo_register_pass(
                &*cgo,
                PassPoint::VectorizerStart as u8,
                altivec_float,
                &null,
            )
        }

        // Outside the registry: it refuses what would compute wrong values.
        if cgo->SoftFloat != 0 {
            kairo_register_pass(
                &*cgo,
                PassPoint::PipelineStart as u8,
                soft_float_check,
                &null,
            )
        }

        // Outside the registry: which registers a call keeps is semantics.
        kairo_register_pass(
            &*cgo,
            PassPoint::PipelineStart as u8,
            eager_bind,
            &null,
        )

        // Outside the registry: the init order is a guarantee, so no
        // --disable-kairo-pass or -O level turns it off.
        if is_library_tu(self._ctx->tu) {
            kairo_register_pass(
                &*cgo,
                PassPoint::PipelineStart as u8,
                library_init_order,
                &null,
            )
        } else {
            kairo_register_pass(
                &*cgo,
                PassPoint::PipelineStart as u8,
                program_init_order,
                &null,
            )
        }

        // Phase B: the headers were parsed once already (HeaderSet). Each TU
        // loads them as ONE implicit PCH, clang's limit: the merged PCH of
        // every set when it built (CodegenPCH), so nothing is re-parsed.
        //
        // Fallback, one PCH per set: the FIRST set loads as the implicit
        // PCH; every other set's headers are `#include`d textually through
        // its wrapper, each spelled so it resolves to what phase A found
        // (HeaderSet::replay_include). Correct: same headers, same order
        // within each set, just re-parsed.
        //
        // Every byte named here was mounted before the fan-out
        // (CodegenRun::mount); a worker only reads its TU's VFS.
        var *ppo = &inv->getPreprocessorOpts()
        if self._iface != &null && self._iface->ok {
            // The chain names the header PCH below it, mounted beside it.
            if !self._iface->mounted {
                kairo::std::ice_fail(
                    "CodegenBackend::run: the interface PCH was not mounted before the fan-out",
                )
            }

            ppo->Includes.clear()
            ppo->ImplicitPCHInclude = kairo::std::to_std_string(
                self._iface->path,
            )

            // Built by this process from these files and this invocation a
            // moment ago: re-checking each of its ~2,000 input files (and
            // the header PCH's below it) per TU proves nothing.
            ppo->DisablePCHOrModuleValidation = clang::DisableValidationForModuleKind::PCH
        } else if self._merged != &null && self._merged->ok {
            if !self._merged->mounted {
                kairo::std::ice_fail(
                    "CodegenBackend::run: the merged PCH was not mounted before the fan-out",
                )
            }

            ppo->Includes.clear()
            ppo->ImplicitPCHInclude = kairo::std::to_std_string(
                self._merged->path,
            )
        } else if self._sets.size() > 0 {
            ppo->Includes.clear()
            var textual_from: usize = 0
            if self._sets[0]->mounted {
                ppo->ImplicitPCHInclude = kairo::std::to_std_string(
                    self._sets[0]->pch_path(),
                )

                textual_from = 1
            }

            // Every textual set goes through one mounted wrapper: the same
            // direct includes by the same resolved paths, inside the FP
            // pragmas that give headers C++'s semantics rather than Kairo's
            // (ClangBackend::header_fp_pragmas, as phase A's buffer has
            // them), and with the C ones extern "C" as phase A parsed them.
            // Preprocessor `Includes` cannot wrap a path themselves.
            for var i: usize = textual_from; i < self._sets.size(); ++i {
                ppo->Includes.push_back(
                    kairo::std::to_std_string(self._sets[i]->wrap_path()),
                )
            }
        }

        // Destroyed below, so its teardown is timed; the `finally` is for the
        // paths that leave before that. Always before the adapter: the engine
        // borrows it.
        var unsafe *ci = @cxx::new clang::CompilerInstance(inv)
        finally {
            if ci != &null {
                @cxx::delete ci
            }
        }

        // createDiagnostics' member form applies the invocation's -W policy
        // itself (ProcessWarningOptions), with fresh counters: pass/fail is
        // per run.
        if !setup_diagnostics(ci, self._vfs, self._adapter, false) {
            return false
        }

        // Not clang's "N errors generated." on stderr: the TU's diagnostics
        // are Kairo's to render, from its sink and in TU order, and that
        // line, written from a worker, would interleave with another's.
        ci->setVerboseOutputStream(&llvm::nulls())
        // ExecuteAction builds the target (createTarget) and, finding none,
        // the FileManager and SourceManager.

        // Clang's phases (parse/sema, IRGen, optimizer, machine code) are
        // timed by clang itself; this folds them into --time-passes under the
        // caller's open region. A no-op unless timing is on.
        //
        // One action class per kind: clang picks the backend output by which
        // CodeGenAction subclass runs (CodegenAction.k).
        //
        // The harvest runs in each arm, before the action is destroyed: the
        // action owns the LLVM module and context, whose destruction is the
        // bulk of the teardown billed below.
        var ok              = false
        var t_teardown: u64 = 0
        time_bill_since("TUSetup", t_setup)
        var clang_time = ktime_clang_begin()
        match act_kind {
            case EmitKind::Asm {
                var act = KairoEmitAsm()
                ok         = self._execute(ci, &act, &act.inj, &clang_time)
                t_teardown = time_clock()
            } case EmitKind::LLVMIR {
                var act = KairoEmitLLVMIR()
                ok         = self._execute(ci, &act, &act.inj, &clang_time)
                t_teardown = time_clock()
            } case EmitKind::LLVMBC {
                var act = KairoEmitLLVMBC()
                ok         = self._execute(ci, &act, &act.inj, &clang_time)
                t_teardown = time_clock()
            } default {
                var act = KairoEmitObj()
                ok         = self._execute(ci, &act, &act.inj, &clang_time)
                t_teardown = time_clock()
            }
        }

        ok = ok && ci->getDiagnostics().getNumErrors() == 0
        @cxx::delete ci
        ci = &null
        time_bill_since("TUTeardown", t_teardown)
        if ok && !self._record.is_empty() && act_kind == EmitKind::LLVMBC {
            self._append_record(out_obj)
        }

        return ok
    }

    /// Adds the cache record to the bitcode object `path`, as a block after
    /// the module (objcache_record_block). One that cannot be written leaves
    /// the object clang wrote, which has no record and so is never stored.
    priv fn _append_record(self, const path: string) {
        var obj = ""
        if LinkFS::is_file(path) && LinkFS::read(path, &obj) {
            publish_bytes(
                path,
                obj.copy() + objcache_record_block(kairo::sref(self._record)),
            )
        }
    }

    /// Runs `act` in `ci` over this TU's stream (`inj` is the action's
    /// own injector) and closes clang's timing capture `clang_time`. The
    /// agreement record is read here, while the action that owns it lives.
    priv fn _execute(self,
                     ci:         unsafe *clang::CompilerInstance,
                     @inout act: clang::FrontendAction,
                     inj:        *KairoInject,
                     clang_time: *KClangTimeCapture) -> bool {
        self._wire(inj)
        self._live_ci = ci
        var ok = ci->ExecuteAction(&act)
        self._live_ci = &null
        ktime_clang_end(*clang_time)
        self._agree_report(inj)
        self._saw_time = self._saw_time || inj->saw_time
        self._unasked  = self._unasked || inj->agree != &null && inj->agree->unasked_places > 0
        return ok
    }

    priv fn _wire(self, inj: *KairoInject) {
        inj->filler    = &self
        inj->locmap    = self._locmap
        inj->kfid      = self._kfid
        inj->ksize     = self._ksize
        inj->arena     = self._arena
        inj->line_scan = self._scan
        // The agreement walk is the line object's: its companions compile
        // the same stream again.
        var *ci = self._ctx->ci
        if !is_null_addr(ci) && self._role != LINE_COMPANION && self._role != LINE_KEYED {
            inj->agree_start(
                ci->codegen.sema_agreement,
                ci->codegen.sema_agreement_repair != 0,
                ci->frontend.verbose,
            )
        }
    }

    /// The agreement walk's findings for the run `inj` drove, reported by
    /// the first run only: every run of one TU walks the same stream.
    priv fn _agree_report(self, inj: *KairoInject) {
        if self._agree_said {
            return
        }

        self._agree_said = true
        inj->agree_report(self._ctx, self._path, &self._agree_found)
    }

    /// The calls clang bound to a declaration Kairo did not choose, as
    /// the walk of this TU's first run found them.
    fn agree_found(self) -> unsafe *[AgreeFinding] {
        return unsafe &self._agree_found
    }

    /// Drops what the runs so far recorded, before the TU compiles again:
    /// the object kept is the next run's, and so are its findings.
    fn forget_runs(self) {
        self._agree_said = false
        self._agree_found.clear()
        self._saw_time = false
        self._unasked  = false
    }

    /// A run of this TU expanded __DATE__, __TIME__ or __TIMESTAMP__ itself
    /// (KairoInject::saw_time).
    fn saw_time(self) -> bool {
        return self._saw_time
    }

    /// A run of this TU put a place of Kairo code into the object that the
    /// fill did not ask for (SemaAgreeTable::unasked_places)
    fn unasked_place(self) -> bool {
        return self._unasked
    }
}

/// A split pass context (Optimize/LineSplit.hh) for the object `role` of a
/// file with the levels `lv`; `tag` is a keyed companion's key. Owned by
/// the job it is made for.
fn line_split_ctx(role:         u8,
                  const tag:    string,
                  const triple: string,
                  const lv:     LineLevels) -> unsafe *kairo::LineSplitCtx {
    var unsafe *c   = @cxx::new kairo::LineSplitCtx()
    var        mark = line_own_marker()
    c->set(role, kairo::sref(mark), kairo::sref(tag), kairo::sref(triple))

    for var i: usize = 0; i < lv.widths.size(); ++i {
        c->add_width(lv.widths[i], kairo::sref(lv.width_tags[i]))
    }

    c->set_base(kairo::sref(lv.base_cpu), kairo::sref(lv.base_features))

    return c
}

/// Where a companion writes beside the line object's output `out`: `suffix`
/// before the extension (`x/m.o` to `x/m.companion.o`).
pub fn line_object_path(const out: string, const suffix: string) -> string {
    var dot   = out.size()
    var slash = 0 as usize
    for var i: usize = 0; i < out.size(); ++i {
        var ch = out.data()[i]
        if ch == ('/' as u8) || ch == ('\\' as u8) {
            slash = i + 1
            dot   = out.size()
        } else if ch == ('.' as u8) && i > slash {
            dot = i
        }
    }

    return out[0..dot].copy() + suffix + out[dot..].copy()
}

/// The objects a `@set_file_target` file compiles to (Optimize/LineSplit.hh).
pub class LineLevels {
    /// The feature words of the line object's compile; "" when the line
    /// adds nothing to the compile line, and the file is an ordinary TU.
    pub var words: string
    /// The lane vector widths whose by-value form the line changes, each
    /// with the tag of its key: the key's features the line has, joined.
    pub var widths:     [u32]
    pub var width_tags: [string]
    /// One keyed companion per tag, and the feature words of its compile:
    /// the compile line plus exactly that key, so every level with the key
    /// shares its copies.
    pub var keyed_tags:  [string]
    pub var keyed_words: [string]
    /// The compile line's CPU, and its features with the line's turned off,
    /// as the split writes them on a body it keeps at that level.
    pub var base_cpu:      string
    pub var base_features: string
}

/// LineLevels of a file with the `@set_file_target` string `text` on
/// architecture `arch` (lane_key_features' by-value key rows). After the backend's
/// startup.
pub fn line_levels(be: *ClangBackend, const text: string, arch: LaneArch) -> LineLevels {
    var out = LineLevels{}
    if text.is_empty() {
        return out
    }

    var words          = be->file_line_words(text)
    var base: [string]
    var adds           = be->line_level_adds(words, &base)
    if adds.is_empty() {
        return out
    }

    out.words = words
    var unsafe *o = be->oracle()
    if o != &null {
        out.base_cpu = o->target_cpu()
    }

    for const *b in base {
        if !out.base_features.is_empty() {
            out.base_features += ","
        }

        out.base_features += "+" + *b
    }

    for const *a in adds {
        if !(*a in base) {
            out.base_features += ",-" + *a
        }
    }

    var widths: [u32] = [128, 256, 512]
    for var w: u32 in widths {
        var have: [string]
        var gain: [string]
        var hits           = false
        for var k in lane_key_features(arch, w) {
            if k.name in adds {
                hits = true
                gain.push(k.name.copy())
            }

            if k.name in base || k.name in adds {
                have.push(k.name.copy())
            }
        }

        if !hits {
            continue
        }

        have.sort()
        gain.sort()
        var tag = ""
        for const *n in have {
            if !tag.is_empty() {
                tag += "_"
            }

            tag += *n
        }

        out.widths.push(w)
        out.width_tags.push(tag.copy())
        if !(tag in out.keyed_tags) {
            out.keyed_tags.push(tag.copy())
            out.keyed_words.push(feature_words(gain))
        }
    }

    return out
}

/// ThreadPool group of the codegen fan-out. 10 is HEADER_BUILD_GROUP, 12
/// CODEGEN_PCH_GROUP.
pub
const CODEGEN_GROUP: u8 = 11

/// ThreadPool group of the interface PCHs, which are built while the
/// fan-out's group hashes streams. 13 is NATIVE_GROUP, 15 SEMA_GROUP
pub
const INTERFACE_GROUP: u8 = 14

/// What every TU of one _codegen shares, read-only during the
/// fan-out: the backend, the plan's tables, the merged PCH and the
/// bytes each TU's VFS mounts.
pub class CodegenRun {
    pub var be: *ClangBackend = unset_ptr<ClangBackend>()
    pub var psym: *PreprocessorSymbolTable = unset_ptr<PreprocessorSymbolTable>()
    pub var instances: *InstantiationRegistry = unset_ptr<InstantiationRegistry>()
    pub var merged: *CodegenPCH? = null
    /// The PCH of each level a line object or keyed companion compiles at
    /// (codegen_pch at those feature words), by the words in `line_words`;
    /// null where the graph has no headers.
    pub var line_words: [string]
    pub var line_pchs:  [*CodegenPCH?]
    pub var mounts:     CodegenMounts
    /// Every record of the build by its C++ name, for the debug-name
    /// rewrite; null when the build emits no debug info.
    pub var dbg_names: *DebugNameIndex? = null

    /// The PCH a TU compiled with the feature words `words` loads: `merged`
    /// for "", else that level's.
    pub fn pch_for(self, const words: string) -> *CodegenPCH? {
        if words.is_empty() {
            return self.merged
        }

        for var i: usize = 0; i < self.line_words.size(); ++i {
            if self.line_words[i] == words {
                return self.line_pchs[i]
            }
        }

        return null
    }

    /// Collects every byte the TUs' VFSs will hold, and marks what it found
    /// mounted (the flags CodegenBackend::run checks). Driver thread, before
    /// the fan-out: after it nothing is mounted or flagged, so the workers
    /// only ever read.
    pub fn mount(self, sets: [const unsafe *HeaderSet;]) {
        if codegen_main_is_file(self.be->invocation()) {
            self.mounts.add_text(codegen_main_path(), "")
        }

        // Every level's PCH that built; the per-set wrappers too unless
        // every one did, since a TU whose PCH failed falls back to them.
        var all_ok = self.merged != &null && unwrap!(self.merged)->ok
        if all_ok {
            self.mounts.add_pch(
                unwrap!(self.merged)->path,
                unsafe &unwrap!(self.merged)->pch->Data,
            )

            unwrap!(self.merged)->mounted = true
        }

        for var p: *CodegenPCH? in self.line_pchs {
            if p == &null || !unwrap!(p)->ok {
                all_ok = all_ok && p == &null
                continue
            }

            self.mounts.add_pch(unwrap!(p)->path, unsafe &unwrap!(p)->pch->Data)
            unwrap!(p)->mounted = true
        }

        if all_ok {
            return
        }

        var fp_open:  [string]
        var fp_close: [string]
        self.be->header_fp_pragmas(&fp_open, &fp_close)
        for var i: usize = 0; i < sets.size(); ++i {
            var unsafe *s = sets[i]
            if s->ok && s->pch->Data.size() > 0 { // a set writes no PCH of its own.
                self.mounts.add_pch(s->pch_path(), unsafe &s->pch->Data)
                s->mounted = true
            }

            var w = ""
            for *l in fp_open {
                w += *l
                w += "\n"
            }

            w += s->replay_lines()
            for *l in fp_close {
                w += *l
                w += "\n"
            }

            self.mounts.add_text(s->wrap_path(), w)
        }
    }
}

/// One Kairo TU's codegen: everything the driver decided for it, and
/// what came back. run() is the whole per-TU compile and runs on any
/// thread; the driver reads `ok`, `written` and drains `sink` after the
/// join, in TU order, so output and diagnostics do not depend on which
/// worker finished first. What --print-cg / --print-ir print goes through
/// `streams`, which keeps it in TU order as well.
pub class CodegenJob {
    pub var fid:   FileID
    pub var ctx:   *ASTContext         = unset_ptr<ASTContext>()
    pub var ksize: u32                 = 0
    pub var print: u8                  = 0 ///< CodegenBackend::set_print_cg
    pub var path:  string ///< the TU's file name, for the printer
    pub var sets:  [unsafe *HeaderSet] ///< the implicit PCH's first (per-set fallback)
    /// The interface PCH of this TU's flavour (Speller::interface_flavour),
    /// or null: the whole stream, as before it.
    pub var iface: *InterfacePCH? = null
    /// The TU's Preamble plan and its context: made once, on the pool
    /// (make_plan), before the instance homes are assigned, since
    /// assign_homes reads every plan; then put under them where it is next
    /// used (home_plan). The key's fill, the interface PCH's stream and
    /// every fill of the TU run this one plan. Owned.
    pub var pcg:     *CodegenContext? = null
    pub var plan:    *EmitPlan?       = null
    pub var kinds:   [EmitKind]
    pub var outs:    [string]                 ///< one per kind
    pub var written: [string]                 ///< the outs that were written, in kind order
    pub var ok:      bool             = false
    /// The TU's clang diagnostics, in Kairo terms. Drained by the driver.
    pub var sink: BufferedDiagSink
    /// The incremental cache (Driver/ObjectCache.k): the stream's hash
    /// (hash_stream), the object key, the record the object is to carry
    /// (empty: none), and whether the store already held the object, so
    /// the fan-out skips this TU.
    pub var stream: string = ""
    /// The files the stream's anchored tokens came from (HashSink::files):
    /// the modules and headers the TU draws on, for its key's headers.
    pub var stream_files: [u32]
    pub var key:          string = ""
    pub var record:       string = ""
    pub var reused:       bool   = false
    /// Whether this TU compiles under an interface PCH when it compiles:
    /// what clang loads differs, so the key says which.
    pub var iface_on: bool = false
    /// Whether the compile that wrote `written` did load the interface PCH.
    /// iface_on is decided before the PCH is built: when its build fails the
    /// driver leaves `iface` null, and a TU clang had something to say about
    /// compiles again without it (run). Either way the object is not the one
    /// a key made with iface_on describes, and is not stored under it.
    pub var iface_used: bool = false
    /// It carries a finding of the interface PCH's Sema agreement walk in a
    /// file that is no TU of the PCH while its key does not name the walk:
    /// another program's walk need not find it, so the object is not stored.
    pub var agree_unkeyed: bool = false
    /// Its compile expanded __DATE__, __TIME__ or __TIMESTAMP__, or a
    /// header its key reaches did (ObjectCache::tu_time), and no
    /// -source-date-epoch fixes them: the object holds when it was built,
    /// so it is neither fetched nor stored.
    pub var time_macro: bool = false
    /// `stream` holds the position of each token: under -g, and for a stream
    /// with a call that asks for its place (HashSink::asks_place)
    pub var place_keyed: bool = false
    /// Clang put a place of Kairo code into the object, and `stream` holds
    /// none: the object is not stored
    pub var place_unkeyed: bool = false
    /// What hash_stream's fill reported, kept apart from ctx->diag_sink: the
    /// codegen-time diagnostics of a TU the cache serves (replay_hashed). A
    /// TU that compiles leaves them here, its own fill reports the same
    priv var _hashed: [*Diagnostic]
    /// The disagreements the Sema agreement pass found in this TU: its
    /// walk's when the TU compiled, the ones stored beside its object when
    /// the object is reused (ObjectCache::fetch). The driver stores them
    /// with the object, and the run that reuses it reports them again.
    pub var agree_found: [AgreeFinding]
    /// `plan` is under the homes assign_homes chose (home_plan).
    pub var plan_homed: bool = false
    /// The fan-out's printed text and this TU's place in it
    /// (CodegenBackend::set_printed_streams). Null when nothing prints.
    pub var streams: *PrintedStreams? = null
    pub var slot:    usize            = 0
    /// A `@set_file_target` file whose line adds features is several
    /// objects of one stream (Optimize/LineSplit.hh): this job's role
    /// (LINE_OBJECT, LINE_COMPANION, LINE_KEYED; 0 for any other TU), the
    /// feature words its compile adds ("" at the compile line's level), and
    /// a keyed companion's key tag. The line object owns its companions,
    /// which render its plan (`owner`) and compile inside its compile, at its
    /// split (line_split_pass), in the run `_line_run`.
    pub var  line_role:  u8                              = 0
    pub var  words:      string
    pub var  key_tag:    string
    pub var  owner:      *CodegenJob?                    = null
    pub var  companions: [*CodegenJob]
    pub var  split:      unsafe *kairo::LineSplitCtx     = &null
    pub var  scan:       unsafe *kairo::LineLoadFindings = &null
    priv var _line_run:  *CodegenRun?                    = null
    priv var _bound:     bool?                           = null  ///< compile_companions' answer

    /// Compiles the TU, with the companions a line object owns.
    pub fn run(self, r: *CodegenRun) {
        if self.reused {
            if self.streams != &null {
                self.streams->done(self.slot)
            }

            return
        }

        self._line_run = r
        self._compile(r)
        if self.line_role == LINE_OBJECT {
            // A companion that failed has said why.
            self.ok = self.ok && (self._bound ?? false)
            self._report_line()
        }
    }

    /// Whether the store served every companion. A line object is reused only
    /// with all of them: one that compiles needs the names the line object's
    /// module holds.
    pub fn companions_reused(const self) -> bool {
        for const *c in self.companions {
            if !(*c)->reused {
                return false
            }
        }

        return true
    }

    /// Compiles the companions the store did not serve, once for all the
    /// kinds the line object writes, and gives its split the symbols they
    /// define. False when one failed.
    pub fn compile_companions(self) -> bool {
        if self._bound == null {
            for var c: *CodegenJob in self.companions {
                if !c->reused {
                    c->_compile(unwrap!(self._line_run))
                }
            }

            self._bound = self._take_companion_defs()
        }

        return self._bound ?? false
    }

    /// The symbols each companion defines, into the line object's split:
    /// what its compile captured, or its stored object's symbol table.
    /// False when one failed or cannot be read.
    priv fn _take_companion_defs(self) -> bool {
        for var c: *CodegenJob in self.companions {
            if !c->ok {
                return false
            }

            var keyed = c->line_role == LINE_KEYED
            if !c->reused {
                self.split->take_defs(*c->split, keyed)
                continue
            }

            if c->written.size() == 0 || !self.split->read_defs(kairo::sref(c->written[0]), keyed) {
                return false
            }
        }

        return true
    }

    /// After the line object's compile: the header code it would run at
    /// load (SC472E), and what its split found broken (an ICE).
    priv fn _report_line(self) {
        var *tu? = self.ctx->tu
        var at   = if (tu != &null) => (unwrap!(tu)->file_target_at) else => SourceRange::invalid()
        if self.scan != &null {
            for var i: usize = 0; i < self.scan->count(); ++i {
                var name = kairo::std::from_std_string<string>(
                    self.scan->name_at(i),
                )

                var file = kairo::std::from_std_string<string>(
                    self.scan->file_at(i),
                )

                var b = self.ctx->diag_sink.report(
                    DiagCode(DiagID::SC472E),
                    at.start,
                    f"'{file}' runs '{name}' at load time, which this file's '@set_file_target' level would build",
                )

                b.first(at)
                b.note(
                    at.start,
                    "code a header runs at load is compiled into every file that imports it, and runs before the program can check the CPU",
                )

                b.emit()
                self.ok = false
            }
        }

        if self.split != &null && self.split->problem_count() > 0 {
            codegen_ice(
                self.ctx,
                at,
                kairo::std::from_std_string<string>(self.split->problem_at(0)),
            )
        }
    }

    /// Makes this job the line object of a file with the levels `lv` on
    /// `triple`, with its companion and one keyed companion per key, each
    /// writing beside every output of this one (line_object_path).
    pub fn make_line(self, const lv: LineLevels, const triple: string) {
        self.line_role = LINE_OBJECT
        self.words     = lv.words.copy()
        self.split     = line_split_ctx(LINE_OBJECT, "", triple, lv)
        self.scan      = @cxx::new kairo::LineLoadFindings()
        self._add_companion(LINE_COMPANION, "", "", triple, lv)
        for var i: usize = 0; i < lv.keyed_tags.size(); ++i {
            self._add_companion(
                LINE_KEYED,
                lv.keyed_words[i],
                lv.keyed_tags[i],
                triple,
                lv,
            )
        }
    }

    priv fn _add_companion(self,
                           role:         u8,
                           const words:  string,
                           const tag:    string,
                           const triple: string,
                           const lv:     LineLevels) {
        var *c = @create CodegenJob()
        c->fid       = self.fid
        c->ctx       = self.ctx
        c->ksize     = self.ksize
        c->path      = self.path.copy()
        c->sets      = self.sets.copy()
        c->kinds     = self.kinds.copy()
        c->line_role = role
        c->words     = words.copy()
        c->key_tag   = tag.copy()
        c->owner     = &self
        c->split     = line_split_ctx(role, tag, triple, lv)
        c->split->set_line(self.split)
        var suffix = if (role == LINE_KEYED) => (".companion-" + tag) else => ".companion"
        for var o in self.outs {
            c->outs.push(line_object_path(o, suffix))
        }

        self.companions.push(c)
    }

    /// The job whose plan this one renders: the line object's for a
    /// companion, else its own.
    priv fn _plan_job(self) -> *CodegenJob {
        if self.owner != &null {
            return unwrap!(self.owner)
        }

        return &self
    }

    priv fn _compile(self, r: *CodegenRun) {
        // The Kairo side of the TU's setup; CodegenBackend::run bills clang's.
        var t_setup = time_clock()
        var *be     = r->be
        // Per TU, as the CompilerInstance is: a ClangLocMap binds the one
        // SourceManager its rebind() saw, and the adapter asks it per
        // diagnostic.
        var        map     = ClangLocMap(be->ksm())
        var unsafe *locmap = unsafe &map
        var unsafe *a      = kairo::std::create<ClangDiagAdapter>()
        finally {
            kairo::std::destroy(a)
        }

        a->sink      = &self.sink
        a->ksm       = be->ksm()
        a->kfid      = self.fid
        a->locmap    = locmap
        a->reanchor  = true
        a->lib_roots = be->library_dirs()
        var *ci = self.ctx->ci
        if !is_null_addr(ci) {
            a->cxx_chain = ci->diag.cxx_chain
        }

        var cg = CodegenBackend(
            be,
            self.ctx,
            self.fid,
            &self.ctx->codegen_alloc,
            self.ksize,
            r->psym,
            r->instances,
        )

        cg.set_print_cg(self.print, self.path.copy())
        cg.set_printed_streams(self.streams, self.slot)
        cg.set_record(self.record)
        cg.set_debug_names(r->dbg_names)
        cg.set_header_sets(self.sets.copy())
        cg.set_codegen_pch(r->pch_for(self.words))
        if self.line_role != 0 {
            cg.set_line(&self)
        }

        cg.set_interface_pch(self.iface)
        var *pj = self._plan_job()
        pj->home_plan()
        cg.set_plan(pj->plan)
        cg.set_clang(be->codegen_vfs(&r->mounts), a, locmap)
        time_bill_since("TUSetup", t_setup)

        self._run_kinds(&cg, a, be)
        self.iface_used = self.iface != &null && self.iface->ok
        // Clang said something about this TU under the interface PCH: it is
        // said again from the whole stream, so a diagnostic names the bytes
        // and the order it always did. The PCH moves where a declaration's
        // tokens came from (the first TU of the build that wrote it) and
        // which TU instantiates a template first; a clean TU is unaffected,
        // and a TU that is not clean is rare enough to pay for twice.
        if self.iface != &null && self.sink.size() > 0 {
            self.sink.discard()
            // clang counts the errors in its client, and a run after one fails
            a->clear()
            self.written.clear()
            cg.set_interface_pch(&null)
            cg.forget_runs()
            self._run_kinds(&cg, a, be)
            self.iface_used = false
        }

        // Of the runs that wrote the object kept.
        if cg.saw_time() {
            self.time_macro = true
        }

        if cg.unasked_place() && !self.place_keyed {
            self.place_unkeyed = true
        }

        // The driver already put the interface PCH's findings for this TU's
        // file here; this TU's own are added after them.
        var        n_pch  = self.agree_found.size()
        var unsafe *found = cg.agree_found()
        for var i: usize = 0; i < found->size(); ++i {
            agree_add(&self.agree_found, n_pch, (*found)[i])
        }

        // TUs after this one dont wait on it anymore
        if self.streams != &null {
            self.streams->done(self.slot)
        }
    }

    fn op finally(self) {
        for var c: *CodegenJob in self.companions {
            @destroy c
        }

        self._free_hashed()

        if self.plan != &null {
            @destroy self.plan
        }

        if self.pcg != &null {
            @destroy self.pcg
        }

        if self.split != &null {
            @cxx::delete self.split
        }

        if self.scan != &null {
            @cxx::delete self.scan
        }
    }

    /// the incremental cache's hash of this TU's stream: the fill
    /// CodegenBackend::fill runs, the whole stream (no interface PCH
    /// pruning, no record), into a HashSink instead of clang, from the
    /// TU's one plan (make_plan), leased as a fill leases it.
    ///
    /// Any thread, as the fan-out's fills are: it reads what Sema
    /// finished and prepare_shared filled, and writes only its own
    /// context and this TU's diag_sink, both under the plan's lease: the
    /// interface PCH's stream may ask for the same plan at the same time
    ///
    /// `places`: hash token positions too, each file by its path in the form
    /// `paths` gives. Without, a stream that turns out to need them is hashed
    /// again
    pub fn hash_stream(self, r: *CodegenRun, paths: *RecordedPaths, places: bool) {
        self.place_keyed = places || self._hash_fill(r, &null)
        if self.place_keyed {
            self._hash_fill(r, paths)
        }
    }

    /// One fill of hash_stream. Whether a call of the stream asks for its
    /// place
    priv fn _hash_fill(self, r: *CodegenRun, paths: *RecordedPaths?) -> bool {
        var hs = HashSink(self.ctx->sm, self.ctx->tcm, paths)
        self.make_plan(r)
        var *plan = unwrap!(self.plan)
        var lease = PlanLease(plan, &hs, self.ctx)
        var mark  = self.ctx->diag_sink.size()
        var *cg   = plan->cg()
        var ir    = EmitIR(cg)
        var ie    = InterfaceEmitter(cg, plan)
        ie.ir = &ir
        ie.run()
        ir.emit_tu(plan)
        ie.emit_home_instantiations()
        self._free_hashed()
        self._hashed      = self.ctx->diag_sink.take_after(mark)
        self.stream       = hs.digest()
        self.stream_files = hs.files()
        return hs.asks_place
    }

    priv fn _free_hashed(self) {
        for var d: *Diagnostic in self._hashed {
            @destroy d
        }

        self._hashed.clear()
    }

    /// Reports what hash_stream's fill found: the TU is not compiled
    pub fn replay_hashed(self) {
        self.ctx->diag_sink.give_back(&self._hashed)
    }

    /// The Preamble plan of this TU, on its own context with no sink yet,
    /// made once: a TU that has one gets it under the assigned homes
    /// (home_plan) and nothing else. Any thread: plans read what Sema
    /// finished and prepare_shared filled, as the fan-out's do.
    pub fn make_plan(self, r: *CodegenRun) {
        if self.plan != &null {
            self.home_plan()
            return
        }

        self.pcg = @create CodegenContext(
            self.ctx,
            &null,
            r->psym,
            r->instances,
        )

        // A line object's stream marks the file's own (Speller::
        // line_own_attr), in the key's hash as in every fill.
        unwrap!(self.pcg)->opts.line_own = self.line_role == LINE_OBJECT
        self.plan = @create EmitPlan(unwrap!(self.pcg), PlanMode::Preamble)
        self.plan->require_shared()
        self.plan->run()
        self.pcg->advance_phase(CodegenPhase::Planned)
    }

    /// `plan` under the homes assign_homes chose (EmitPlan::rehome), once.
    /// The TU's own task calls it before the plan fills; the driver only
    /// assigns the homes.
    pub fn home_plan(self) {
        if self.plan == &null || self.plan_homed {
            return
        }

        self.plan->rehome()
        self.plan_homed = true
    }

    /// Every kind in one stream each, `ok` and `written` set from them.
    priv fn _run_kinds(self, cg: *CodegenBackend, a: unsafe *ClangDiagAdapter, be: *ClangBackend) {
        a->BeginSourceFile(be->invocation()->getLangOpts(), &null)
        self.ok = true
        for var k: usize = 0; k < self.kinds.size(); ++k {
            // Every run re-fills the same stream; print it once.
            if k > 0 {
                cg->set_print_cg(0, self.path.copy())
            }

            if !cg->run(self.outs[k].copy(), self.kinds[k]) {
                self.ok = false
                break
            }

            self.written.push(self.outs[k].copy())
        }

        // Flush any builder still open BEFORE the sink is read or drained,
        // or the last diagnostic is silently dropped.
        a->EndSourceFile()
        a->finish()
    }
}

/// What CodegenQueue::work does with each TU: compile it, make its
/// Preamble plan (CodegenJob::make_plan), or hash the stream its fill
/// would write (CodegenJob::hash_stream).
pub enum QueueStep derives u8 {
    Compile = 0,
    Plan,
    HashStream,
}

/// The TUs of one fan-out, handed out one at a time to whichever
/// worker asks next (work()). Biggest first: the user's TU is often
/// several times the rest, and started last it would be the whole
/// tail. Which worker ran a TU never shows: each writes only its own
/// CodegenJob, and the driver reads them in TU order after the join.
pub class CodegenQueue {
    pub var run:  *CodegenRun = unset_ptr<CodegenRun>()
    pub var step: QueueStep   = QueueStep::Compile
    /// HashStream only: hash_stream's
    pub var  paths:  *RecordedPaths            = unset_ptr<RecordedPaths>()
    pub var  places: bool                      = false
    priv var _jobs:  [*CodegenJob]
    priv var _order: [usize]
    priv var _next:  kairo::std::Atomic<usize> = kairo::std::Atomic<usize>(0)

    pub fn add(self, j: *CodegenJob) {
        self._jobs.push(j)
    }

    pub fn size(self) -> usize {
        return self._jobs.size()
    }

    /// By Kairo byte size, descending; ties in TU order. A proxy for the
    /// TU's cost that needs no planning: emitted C++ grows with the source.
    pub fn schedule(self) {
        self._order.clear()
        for var i: usize = 0; i < self._jobs.size(); ++i {
            var at = self._order.size()
            while at > 0 && self._jobs[self._order[at - 1]]->ksize < self._jobs[i]->ksize {
                at -= 1
            }

            self._order.insert(at as usize, i)
        }
    }

    /// One worker's loop: take the next TU until none is left.
    pub fn work(self) {
        while true {
            var i = self._next.fetch_add(1, kairo::std::MemoryOrder::relaxed)
            if i >= self._order.size() {
                return
            }

            var *job = self._jobs[self._order[(i)]]
            if self.step == QueueStep::Plan {
                job->make_plan(self.run)
                continue
            }

            if self.step == QueueStep::HashStream {
                job->hash_stream(self.run, self.paths, self.places)
                continue
            }

            job->run(self.run)
            // Phase 2 is codegen (ProgressMeter::Phase); Codegen cannot import Driver/.
            ProgressMeter::tick(2, job->path.c_str())
        }
    }
}
