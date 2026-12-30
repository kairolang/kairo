/// --- The Kairo Project ---------------------------------- Sema/Sema.k --- ///
///
/// The sema DRIVER: entry point, pass schedule, phase gates.
///
///   This class holds STATE AND SCHEDULE ONLY zero semantic logic. Every
///   time a check_* / resolve_* helper wants to land here, it is either a
///   pass (own file, borrows *SemaContext, RAV/ASTWriter for traversal) or
///   a component on SemaContext (like the shared lookup core). That single
///   discipline is what separates this design from Clang's Sema, which
///   grew into a 50k-line method soup nobody can instantiate a piece of.
///
///   Passes communicate ONLY through the AST (resolved links, type_ slots,
///   poison bits, redecl chains) and registries never through each other.
///
///   API shape mirrors ASTParse: construct with the context handles, then
///   one entry call. run() is the parse() analog; run_to() exists for
///   tests and IDE partial runs.
///
///     var sem = Sema(ctx, g_scope);
///     if !sem.run() { /* diags already emitted */ }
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

ffi "c++" import "Native/Types.hh" // ice_fail
ffi "c++" import "cstdlib"

import AST::Context::ASTContext::ASTContext
import AST::Context::DepLog::DepLogScope
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import Driver::TUStage::TUStage
import Native::Shims::{
    purity_can_crash,
    purity_inferred_const,
    purity_inferred_pure,
    purity_unproven_call,
    purity_unproven_loop,
}
import Optimize::EnumLayout::{
    EnumLayoutLowering,
    EnumLayoutQuery,
}
import Optimize::FnPurity::FnPurityCheck
import Optimize::ParamPassInference::ParamPassInference
import Optimize::PatternCompilation::PatternCompilation
import Sema::Check::AlwaysInline::AlwaysInlineCheck
import Sema::Check::ArenaEscape::ArenaEscapeCheck
import Sema::Check::ArgumentOrderLint::ArgumentOrderLint
import Sema::Check::ArrayIndex::{
    ArrayIndexCheck,
    ExtentInstanceCheck,
}
import Sema::Check::Attribute::AttributeCheck
import Sema::Check::BaseInit::BaseInitCheck
import Sema::Check::CRTPHook::CRTPHookCheck
import Sema::Check::CallConv::CallConvCheck
import Sema::Check::ClassAllocator::ClassAllocatorCheck
import Sema::Check::ClassLifecycle::ClassLifecycle
import Sema::Check::ClosureCaptures::ClosureCaptures
import Sema::Check::ConditionalExtension::ConditionalExtensionCheck
import Sema::Check::Conformance::{
    ConformanceChecking,
    PartialConformance,
}
import Sema::Check::ConstraintExtraction::ConstraintExtraction
import Sema::Check::ControlFlowAnalysis::ControlFlowAnalysis
import Sema::Check::CtorInit::CtorInitCheck
import Sema::Check::Destructible::DestructibleCheck
import Sema::Check::EvalUsage::EvalUsageChecking
import Sema::Check::FeatureGate::FeatureGateCheck
import Sema::Check::FfiRefReturn::FfiRefReturnCheck
import Sema::Check::FieldOrderLint::FieldOrderLint
import Sema::Check::FinalExtension::FinalExtensionCheck
import Sema::Check::FlagGates::FlagGates
import Sema::Check::ForCopyLint::ForCopyLint
import Sema::Check::GeneratorEscape::GeneratorEscapeCheck
import Sema::Check::Handler::HandlerCheck
import Sema::Check::Init::InitCheck
import Sema::Check::InterfaceComposition::InterfaceComposition
import Sema::Check::LaneLevel::LaneLevelCheck
import Sema::Check::Memberwise::MemberwiseCheck
import Sema::Check::MixinObject::MixinObjectCheck
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::NamingFixIts::NamingFixIts
import Sema::Check::OperatorSignature::OperatorSignatureCheck
import Sema::Check::Pack::PackChecking
import Sema::Check::PanicEffect::PanicEffectChecking
import Sema::Check::ParamNearMiss::BodilessNearMissCheck
import Sema::Check::Pattern::PatternChecking
import Sema::Check::QuadraticLoopLint::QuadraticLoopLint
import Sema::Check::RangeBindingLint::RangeBindingLint
import Sema::Check::ReturnPath::ReturnPathCheck
import Sema::Check::RuntimeShape::RuntimeShapeCheck
import Sema::Check::ScopeEscape::ScopeEscapeCheck
import Sema::Check::Shadow::ShadowCheck
import Sema::Check::ShorthandLint::ShorthandLint
import Sema::Check::StaticLoopWriteLint::StaticLoopWriteLint
import Sema::Check::TargetAttr::TargetCheck
import Sema::Check::TypeCycle::TypeCycleCheck
import Sema::Check::ValueCategoryPass::ValueCategoryPass
import Sema::Check::WhereGuard::WhereGuardCheck
import Sema::Expand::AllocSugar::AllocSugarDesugar
import Sema::Expand::DeclaredQuery::DeclaredQueryFolding
import Sema::Expand::EvalIfFolding::EvalIfFolding
import Sema::Expand::ForeignMacro::ForeignMacroResolve
import Sema::Expand::PrimitiveLimit::PrimitiveLimitDesugar
import Sema::Expand::Requires::RequiresDesugar
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::Expand::ScopedArena::ScopedArenaMethods
import Sema::Lower::Atomic::AtomicLowering
import Sema::Lower::Call::CallLowering
import Sema::Lower::Coalesce::CoalesceLowering
import Sema::Lower::CopyMove::CopyMoveLowering
import Sema::Lower::CtorInit::CtorInitLowering
import Sema::Lower::ExprBodyDesugar::ExprBodyDesugar
import Sema::Lower::Extension::ExtensionLowering
import Sema::Lower::ExtentFold::ExtentFold
import Sema::Lower::FString::FStringLowering
import Sema::Lower::FieldForm::FieldForm
import Sema::Lower::FieldInit::FieldInitLowering
import Sema::Lower::Finally::FinallyLowering
import Sema::Lower::ImplicitConv::ImplicitConvLowering
import Sema::Lower::InitElision::InitElision
import Sema::Lower::Iter::IterLowering
import Sema::Lower::JumpPad::JumpPadLowering
import Sema::Lower::Label::LabelLowering
import Sema::Lower::ListLiteral::ListLiteralLowering
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::Match::MatchLowering
import Sema::Lower::NarrowedAccess::NarrowedAccessLowering
import Sema::Lower::NullTest::NullTestLowering
import Sema::Lower::NullableType::NullableTypeLowering
import Sema::Lower::Operator::OperatorLowering
import Sema::Lower::Panic::{
    PanicInstances,
    PanicLowering,
}
import Sema::Lower::Range::RangeLowering
import Sema::Lower::RuntimeArray::RuntimeArrayLowering
import Sema::Lower::ScopedParam::ScopedParamLowering
import Sema::Lower::Script::ScriptLowering
import Sema::Lower::Sequence::{
    SequenceCheck,
    SequenceLowering,
}
import Sema::Lower::String::StringLowering
import Sema::Lower::Tuple::TupleLowering
import Sema::Lower::Unit::UnitLowering
import Sema::Lower::VariantInit::VariantInitLowering
import Sema::Lower::WhereDispatch::WhereDispatchLowering
import Sema::Lower::WitnessBody::WitnessBodyLowering
import Sema::Lower::Zst::ZstLowering
import Sema::Lower::ZstParam::ZstParamLowering
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::ChainBinding::ChainBinding
import Sema::Resolve::ImportResolution::{
    ImportResolution,
    report_qualified_uses,
}
import Sema::Resolve::MemberLookup::extension_decls_in
import Sema::Resolve::NameResolution::NameResolution
import Sema::Resolve::RedeclMerge::RedeclMerge
import Sema::Resolve::TypeResolve::TypeResolution
import Sema::Resolve::ValueRun::ValueBuilding
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::ExprTyper::ExprTyper
import Sema::Verify::ArmOrder::ArmOrderCheck
import Sema::Verify::ForeignName::CxxNameCheck
import Sema::Verify::JumpLabel::JumpLabelCheck
import Sema::Verify::LoopContext::LoopContextCheck
import Sema::Verify::ModulePin::ModulePinCheck
import Sema::Verify::PatternBinding::PatternBindingCheck
import Support::NullAddr::is_null_addr
import Support::TimeReport::TimeRegion
import std::io

// Pass imports land here as each pass becomes real, e.g.:
//   import Sema::NameResolution::*;
//   import Sema::TypeChecking::*;
// The driver is the ONLY file that imports passes; passes import
// SemaContext and never this file (import-cycle rule, see SemaContext.k).

/// Where a Sema is in the steps a driver runs it in, beside
/// `sc.phase`. The phase names the last stage that finished; these are
/// the facts it cannot hold: a stage done in part on purpose (T's
/// pre-pass for an import cycle's lockstep, the typed checks of a split
/// run, which leave the phase at TypesResolved), and a hard stop, after
/// which the phase still names the stage that stopped.
///
///        Running -> TypesPreDone -> BodiesTyped -> FrontDone, in that order,
///        and any of them -> Stopped, which is final: run_to refuses a Stopped Sema, because a
///        continuation would carry it on past its stop (into T over names N
///        could not bind, which is cascade noise by _hard_stop's policy).
///
///        A plain u8: one thread at a time writes it (a pool worker during
///        the front, SemaSlot::run_front), and the driver reads it after the
///        slot's `done` publish, which orders the two.
pub enum SemaRun derives u8 {
    Running = 0,  ///< none of the below yet.
    TypesPreDone, ///< resolve_types_pre ran; ChainBinding may follow.
    BodiesTyped,  ///< type_bodies ran; a check may read a callee's body.
    FrontDone,    ///< the typed checks before Conformance ran.
    Stopped,      ///< a stage's hard stop ended a run_to.
}

pub class Sema {
    pub var  sc:   SemaContext
    priv var _run: SemaRun     = SemaRun::Running
    /// sc.phase when the run stopped; read only once `_run` is Stopped.
    priv var _stop_phase: SemaPhase = SemaPhase::Parsed
    /// The driver runs a TU's typed checks up to ConformanceChecking on
    /// a pool worker, side by side with the other TUs of its import wave, and
    /// ConformanceChecking itself later on the driver thread, in import
    /// order: Conformance makes instances live and walks their bodies, and
    /// which TU gets there first decides where an instance diagnostic is
    /// reported (`use_at`), so it stays serial. With this set, the typed
    /// checks stage stops before Conformance and leaves the phase at
    /// TypesResolved; the next run_to resumes at Conformance.
    pub var split_conformance: bool = false

    pub fn run_state(self) -> SemaRun {
        return self._run
    }

    /// The typed checks before Conformance have run, so a split run that
    /// stopped at TypesResolved stopped there on purpose and continues; one
    /// that stopped earlier hit a hard stop and must not be continued. A
    /// stop after them (a later stage's, phase Typed or past) leaves them run.
    pub fn checks_front_done(self) -> bool {
        if self._run == SemaRun::Stopped {
            return (self._stop_phase as u8) >= (SemaPhase::Typed as u8)
        }

        return self._run == SemaRun::FrontDone
    }

    /// A stage's hard stop ended a run_to. A driver that continues a TU in
    /// steps asks this, not run_to's result, which is also false for
    /// a TU that merely has errors.
    pub fn stopped(self) -> bool {
        return self._run == SemaRun::Stopped
    }

    /// The hard stop T's own gate would have made, for a run that paused at
    /// the end of T (TypesPreDone at TypesResolved) and was then given
    /// errors of T's that a parallel front deferred to the driver
    /// (FrontendAction::_settle_once): the TU stops after T exactly as a
    /// one-thread run, which reported them inside T, stops it. A run past
    /// T, or one already stopped, is left alone.
    pub fn stop_if_types_errored(self) {
        if self._run == SemaRun::TypesPreDone
            && self.sc.phase == SemaPhase::TypesResolved
            && self._hard_stop() {
            self._stop()
        }
    }

    /// The only way into Stopped.
    priv fn _stop(self) -> bool {
        // SC388W held for NamingFixIts, which will not run: report it plain.
        NamingFixIts::flush(&self.sc)
        self._stop_phase = self.sc.phase
        self._run        = SemaRun::Stopped
        return false
    }

    /// The forward transitions, one step each: Running -> TypesPreDone ->
    /// BodiesTyped -> FrontDone. A skipped or repeated step is a driver schedule bug (a
    /// second T pre-pass would re-resolve every type; typed checks before it
    /// read types nothing resolved).
    priv fn _advance_run(self, to: SemaRun) {
        eval if !defined!(NDEBUG) {
            if (to as u8) != (self._run as u8) + 1 || to == SemaRun::Stopped {
                kairo::std::ice_fail(
                    r"Sema: run state must advance one step at a time, and not past a stop",
                )
            }
        }

        self._run = to
    }

    /// The TU's lifecycle facts. A member, not a stage local: the checks
    /// fill the memo and --print-sema reads it after the run returns.
    /// Sema only runs it; readers reach it through sc.lifecycle
    /// (lifecycle_of), never through this field.
    priv var lifecycle: ClassLifecycle
    /// Answers the conformance conjuncts a partial specialization is
    /// selected by; readers reach it through sc.partial_oracle.
    priv var partial_oracle: PartialConformance
    /// Runs the constructor calls in generic value arguments; readers reach
    /// it through sc.value_oracle.
    priv var value_oracle: ValueBuilding

    /// Mirrors ASTParse's ctor: wire handles, no work. ctx->tu must be a
    /// fully parsed TranslationUnit (dc_symbols frozen, out_of_line
    /// collected) i.e. ASTParse::parse() returned it.
    pub fn Sema(self, ctx: *ASTContext?, g: *GlobalDisambigTable) {
        // From here on the tree is no longer the parser's (the serializer's
        // gate, TranslationUnit::stage).
        if ctx != &null && ctx->tu != &null {
            unwrap!(ctx->tu)->advance(TUStage::Sema)
        }

        self.sc = SemaContext(unwrap!(ctx), g)
        // Only now: `sc` was assigned from a temporary, and the instance
        // keeps `&self.sc` while `sc` keeps `&self.lifecycle`, so both have
        // to be the members' final addresses.
        self.lifecycle.bind(&self.sc)
        self.sc.lifecycle = unsafe &self.lifecycle
        self.partial_oracle.bind(&self.sc)
        self.sc.partial_oracle = &self.partial_oracle
        self.value_oracle.bind(&self.sc)
        self.sc.value_oracle = &self.value_oracle
    }

    /// # Entry points

    /// Full pipeline: I -> N -> T -> checks -> lowerings -> M1 -> M2.
    /// Returns false if a hard gate stopped the run; diagnostics are
    /// already in the sink either way.
    pub fn run(self) -> bool {
        return self.run_to(SemaPhase::Complete)
    }

    /// Run up to and including `target`. Partial runs are for tests and
    /// IDE queries (hover needs N, not codegen lowering). Each stage
    /// advances sc.phase; a re-entrant call continues from the current
    /// phase rather than re-running completed stages.
    /// --print-stats (for measuring): the sum of every TU's ast arena, so a
    /// stage that allocates in another TU (an instance's home) still counts.
    priv fn _arena_total(self) -> usize {
        if !self.sc.opts.print_stats || is_null_addr(self.sc.g) {
            return 0
        }

        var tot: usize = 0
        var fids       = self.sc.g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            var *c? = self.sc.g->get_context(fids[i])
            if c != &null {
                tot += c->ast_alloc.profile().bytes_allocated
            }
        }

        return tot
    }

    priv fn _arena_note(self, const stage: string, before: usize) {
        if !self.sc.opts.print_stats {
            return
        }

        var after = self._arena_total()
        io::eprintln(
            f"[stats] sema stage {stage}: ast arena +{after - before} B",
        )
    }

    /// One pass of the schedule, in its own time region: `P` is built on
    /// this TU's context and run.
    priv fn <P: type> _pass(self, const region: string) {
        var _p = TimeRegion(region)
        P(&self.sc).run()
    }

    /// _pass for a lowering, which also notes the arena growth it caused
    /// under --print-stats, as `L:<region>`.
    priv fn <P: type> _lowering(self, const region: string) {
        var _p  = TimeRegion(region)
        var _ma = self._arena_total()
        P(&self.sc).run()
        if self.sc.opts.print_stats {
            self._arena_note("L:" + region, _ma)
        }
    }

    pub fn run_to(self, target: SemaPhase) -> bool {
        // A stop is final: the phase still names the stage that stopped,
        // so a continuation would run the next stage over its errors.
        if self._run == SemaRun::Stopped {
            eval if !defined!(NDEBUG) {
                kairo::std::ice_fail(
                    r"Sema: run_to on a run a hard stop ended (ask stopped() first)",
                )
            }

            return false
        }

        // A split run's typed checks end short of Typed (the phase stays
        // TypesResolved until Conformance): asked for more than Typed in the
        // same call, the late checks would run before Conformance.
        eval if !defined!(NDEBUG) {
            if self.split_conformance
                && self._run != SemaRun::FrontDone
                && (target as u8) > (SemaPhase::Typed as u8) {
                kairo::std::ice_fail(
                    r"Sema: a split run is taken to Typed first, then continued",
                )
            }
        }

        if self.sc.tu == &null {
            return self._stop()
        }

        // --check-past-syntax-errors: a file with syntax errors, or one that
        // imports such a file, is not checked at all (Driver/CompilerRecovery.k).
        // A hard stop, so no driver path carries it on past this.
        if !is_null_addr(self.sc.ctx) && self.sc.ctx->syntax_skipped {
            return self._stop()
        }

        // Every read a pass makes from here on is this TU's
        // (AST/Context/DepLog.k); null, and a no-op, without the dump flags.
        var _deps = DepLogScope(self.sc.tu->dep_log)

        if !self._gate(SemaPhase::Parsed, target) {
            return self._done()
        }

        var _m_imports = self._arena_total()
        if !self._stage_imports() {
            return self._stop()
        }

        self._arena_note("imports", _m_imports)

        if !self._gate(SemaPhase::ImportsResolved, target) {
            return self._done()
        }

        var _m_expand = self._arena_total()
        if !self._stage_expand() {
            return self._stop()
        }

        self._arena_note("expand", _m_expand)

        if !self._gate(SemaPhase::Expanded, target) {
            return self._done()
        }

        var _m_verify = self._arena_total()
        if !self._stage_verify() {
            return self._stop()
        }

        self._arena_note("verify", _m_verify)

        if !self._gate(SemaPhase::Verified, target) {
            return self._done()
        }

        var _m_name_resolution = self._arena_total()
        if !self._stage_name_resolution() {
            return self._stop()
        }

        self._arena_note("name_resolution", _m_name_resolution)

        if !self._gate(SemaPhase::NamesResolved, target) {
            return self._done()
        }

        var _m_type_resolution = self._arena_total()
        if !self._stage_type_resolution() {
            return self._stop()
        }

        self._arena_note("type_resolution", _m_type_resolution)

        if !self._gate(SemaPhase::TypesResolved, target) {
            return self._done()
        }

        var _m_typed_checks = self._arena_total()
        if !self._stage_typed_checks() {
            return self._stop()
        }

        self._arena_note("typed_checks", _m_typed_checks)

        // The panic-set barrier sits between these two (SemaPhase::Typed):
        // the driver takes every TU of an import cycle to Typed, solves
        // their sets (EffectPropagation), then continues each.
        if !self._gate(SemaPhase::Typed, target) {
            return self._done()
        }

        var _m_checks = self._arena_total()
        if !self._stage_checks() {
            return self._stop()
        }

        self._arena_note("checks", _m_checks)

        if !self._gate(SemaPhase::Checked, target) {
            return self._done()
        }

        var _m_lowerings = self._arena_total()
        if !self._stage_lowerings() {
            return self._stop()
        }

        self._arena_note("lowerings", _m_lowerings)

        if !self._gate(SemaPhase::Lowered, target) {
            return self._done()
        }

        var _m_mono_collect = self._arena_total()
        if !self._stage_mono_collect() {
            return self._stop()
        }

        self._arena_note("mono_collect", _m_mono_collect)

        if !self._gate(SemaPhase::MonoCollected, target) {
            return self._done()
        }

        var _m_mono_instantiate = self._arena_total()
        if !self._stage_mono_instantiate() {
            return self._stop()
        }

        self._arena_note("mono_instantiate", _m_mono_instantiate)

        return self._done()
    }

    /// # Gates

    /// True if the pipeline should continue past `reached` toward `target`.
    priv fn _gate(self, reached: SemaPhase, target: SemaPhase) -> bool {
        // already past this stage (re-entrant run_to continuation)?
        if (self.sc.phase as u8) > (reached as u8) {
            return true
        }

        return (target as u8) > (reached as u8)
    }

    /// True if `done_phase` was already reached: the stage is complete
    /// from a previous run_to and must no-op (re-running a stage would
    /// both redo work and trip advance_phase's monotonicity assert).
    priv fn _already(self, done_phase: SemaPhase) -> bool {
        return (self.sc.phase as u8) >= (done_phase as u8)
    }

    priv fn _done(self) -> bool {
        return !self.sc.errored()
    }

    /// Hard error gate between stages. Resolution stages (I/N/T) stop the
    /// pipeline on errors running lowerings over a tree with unresolved
    /// names produces cascade noise, not information. Check/lowering
    /// stages keep going where they can; poisoned nodes carry the state.
    priv fn _hard_stop(self) -> bool {
        // Contained errors (SemaContext::contained_errors) poison their own
        // uses; only the rest stop the pipeline.
        return self.sc.error_delta() > self.sc.contained_errors
    }

    /// # Stages (schedule only; bodies live in the pass files)
    ///
    /// Each stage: run the pass(es), advance the phase, apply the gate
    /// policy. As passes land, the TODO line becomes:
    ///     ImportResolution(&self.sc).run();

    /// Phase I. PRE: imported TUs parsed + frozen (import-DAG order is the
    /// DRIVER CALLER's job, same begin/finish discipline as
    /// GlobalDisambigTable). POST: tu->import_overlay built; TU self-
    /// contained. Import-existence errors live here, nowhere else.
    priv fn _stage_imports(self) -> bool {
        if self._already(SemaPhase::ImportsResolved) {
            return true
        }

        var _t = TimeRegion("Imports")
        self.sc.require_phase(SemaPhase::Parsed)
        ImportResolution(&self.sc).run()
        self.sc.advance_phase(SemaPhase::ImportsResolved)
        return !self._hard_stop()
    }

    /// Phase E. Surface normalization: pure AST->AST rewrites that must run
    /// before N/T so name/type resolution see canonical syntax. PRE: imports
    /// resolved. POST: inline generic bounds hoisted into requires_clause
    /// (the inline lists are empty; requires_clause is the single source of
    /// truth). These passes need nothing past Parsed structurally; they sit
    /// after I only because the schedule is linear. Macro expansion and eval
    /// lowering land here too when implemented.
    priv fn _stage_expand(self) -> bool {
        if self._already(SemaPhase::Expanded) {
            return true
        }

        var _t = TimeRegion("Expand")
        self.sc.require_phase(SemaPhase::ImportsResolved)
        // `@no_warn(CODE)` scopes, before every pass that can warn: a
        // warning inside the declaration is dropped at the sink whichever
        // pass reports it. The codes are validated by AttributeCheck::run.
        {
            var _p = TimeRegion("NoWarnScopes")
            AttributeCheck(&self.sc).register_suppressions()
        }

        // First: no later pass may see an untaken `eval if` branch (Compiler/Spec/Eval.md#folding-eval-if).
        // The exception is a declaration-scope one on a type fact: it is
        // deferred, V, N, T and RedeclMerge see all of its branches, and
        // EvalIfLateFolding decides it in the T stage (Compiler/Spec/Eval.md#deferred-conditions).
        // Before it: `eval if i32::MAX > N` folds a literal, as every later
        // pass reads one.
        self._pass<PrimitiveLimitDesugar>("PrimitiveLimits")
        // `NAME!`: a C macro's value, for the same reason (`eval if W! > 8`)
        self._pass<ForeignMacroResolve>("ForeignMacros")

        // `@create` / `@destroy` are calls of alloc.k's create / destroy:
        // rewritten before N, so the minted callee binds as a written
        // one does and no later pass meets the attribute.
        self._pass<AllocSugarDesugar>("AllocSugar")
        self._pass<EvalIfFolding>("EvalIfFolding")
        // `@allocator(A)` on a function or block: its
        // __builtin_set_scoped_allocator<A> guard, prepended as a statement, before N for
        // the same reason; on a class or struct, the two arena fields,
        // before T lays the record out. After the fold, which rebuilds a
        // record's field list: the end field stays last.
        self._pass<ScopedAllocatorExpand>("ScopedAllocator")

        // After the fold, so a name only an untaken branch declares is gone:
        // each `__builtin_is_declared<P>()` left becomes its answer. Before
        // N and T, which would report the path it asks about when the
        // answer is no.
        self._pass<DeclaredQueryFolding>("DeclaredQueryFolding")

        // TODO(sema): MacroExpansion(&self.sc).run();
        var desugar = RequiresDesugar(self.sc.ctx)
        desugar.run(self.sc.tu)
        self.sc.advance_phase(SemaPhase::Expanded)
        return !self._hard_stop()
    }

    /// Phase V. Structural verification over the expanded tree: rules
    /// that are plainly illegal without names or types (break/continue
    /// context, label sanity). Pure reads; poison-free these checks
    /// are independent, so report all of them and keep going. Errors
    /// here still hard-stop before N: a structurally illegal tree is
    /// not worth resolving.
    priv fn _stage_verify(self) -> bool {
        if self._already(SemaPhase::Verified) {
            return true
        }

        var _t = TimeRegion("Verify")
        self.sc.require_phase(SemaPhase::Expanded)

        // Per pass, not one number for the stage. Five independent full-tree
        // walks (and one look at the TU's pin): the whole question here is which of them is worth fusing.
        // Unreachable code is not here: it needs `!` types (ControlFlowAnalysis, in C).
        self._pass<LoopContextCheck>("LoopContext")
        self._pass<ArmOrderCheck>("ArmOrder")
        self._pass<JumpLabelCheck>("JumpLabel")
        self._pass<PatternBindingCheck>("PatternBinding")
        self._pass<CxxNameCheck>("CxxName")
        self._pass<ModulePinCheck>("ModulePin")

        // Future Verify passes append here, one visible list.
        self.sc.advance_phase(SemaPhase::Verified)
        return !self._hard_stop()
    }

    /// Phase N, two halves one pass. (a) decl validation over frozen
    /// cells: link Redeclarable chains, validate overload sets, group
    /// specializations, attach tu->out_of_line, populate sc.well_known.
    /// (b) binding: every ident/chain-head/pattern-head gets
    /// resolved_decl. Redefinition + unresolved-ident errors live here.
    priv fn _stage_name_resolution(self) -> bool {
        if self._already(SemaPhase::NamesResolved) {
            return true
        }

        var _t = TimeRegion("Names")
        self.sc.require_phase(SemaPhase::Verified)
        var nr = NameResolution(&self.sc)
        nr.run()
        // Between N and T, and only in the builtin TU: N has bound the names,
        // and T has not yet resolved `[T;]` in `Vector(items: const [T;])`,
        // which needs the Slice handle this fills. Every other TU's call is a
        // fid compare and a return.
        nr.fill_lang_items()
        self.sc.advance_phase(SemaPhase::NamesResolved)
        // N's errors stop the pipeline AFTER T, not here. N poisons every
        // name it could not bind, so T over the rest of the TU is
        // information, and it is what gives the declarations their types:
        // stopped here, one undeclared name in one method BODY left every
        // signature in the TU unresolved, and each importer's call into it
        // failed "parameter type is unresolved" (self-host: a `std::print`
        // in Command::print_help, 363 SC063E on `cmd->define<FlagKind::X>`).
        // T's own gate counts N's errors, so nothing past T runs.
        return true
    }

    /// Phase T. Every non-dependent Type node -> canonical; dependent
    /// types MARKED, not resolved (hard invariant #5). Then the bound table
    /// is built from the requires clauses, and every chain step decidable
    /// from declared types, or from a parameter's BOUND, is bound
    /// (ChainBinding: base-walk PRE is T complete, Compiler/Spec/Generics.md#partial-selection).
    /// Arity / unknown-type-name / no-member errors live here.
    priv fn _stage_type_resolution(self) -> bool {
        if self._already(SemaPhase::TypesResolved) {
            return true
        }

        var _t = TimeRegion("Types")
        self.sc.require_phase(SemaPhase::NamesResolved)
        self.resolve_types_pre()
        // Which members a struct's `impl Eq` / `Hash` / `Ord` had written
        // from its fields stand: an `extend`'s own wins, a field without the
        // operation is SC398E. Before ChainBinding, which binds their
        // bodies' member steps (a field's `hash`) and would report them.
        self._pass<MemberwiseCheck>("Memberwise")
        self._pass<ChainBinding>("ChainBinding")
        // every module path N and T bound without an import is counted now
        report_qualified_uses(&self.sc)

        self.sc.advance_phase(SemaPhase::TypesResolved)
        return !self._hard_stop()
    }

    /// Everything of T before ChainBinding, once. Split out for an import
    /// cycle's lockstep (CompilerInstance::_sema_group): ChainBinding walks
    /// OTHER TUs' records: a base's members through `derives` edges T
    /// resolves, so every TU of the group runs this first, then each
    /// binds. Run whole per TU, a TU early in the cycle bound `n->range`
    /// before the TU declaring `LabeledStmt derives Stmt` had resolved that
    /// edge, and the base's members were missing (R025E).
    pub fn resolve_types_pre(self) {
        // Ran already (TypesPreDone or later), or stopped: a stop before T
        // never reaches here (the lockstep asks first), one in T is after it.
        if self._run != SemaRun::Running {
            eval if !defined!(NDEBUG) {
                if self._run == SemaRun::Stopped
                    && (self._stop_phase as u8) < (SemaPhase::NamesResolved as u8) {
                    kairo::std::ice_fail(
                        r"Sema: T's pre-pass asked of a run stopped before N",
                    )
                }
            }

            return
        }

        self._advance_run(SemaRun::TypesPreDone)
        self.sc.require_phase(SemaPhase::NamesResolved)
        var _deps = DepLogScope(unwrap!(self.sc.tu)->dep_log)
        self._pass<TypeResolution>("TypeResolve")
        self._pass<RedeclMerge>("RedeclMerge")

        // Compiler/Spec/Eval.md#deferred-conditions: the declaration-scope `eval if`s E deferred on a type
        // fact, decided now that every canonical exists and every function
        // chain is linked (RedeclMerge kept sibling branches apart). Before
        // everything that reads a record's members as final --
        // InterfaceComposition, ConstraintExtraction, ChainBinding here, and
        // TypeCycleCheck, ShadowCheck and the rest in the checks, so none
        // of them sees a discarded branch, and X, the lowerings and codegen
        // see one branch as if E had folded it.
        {
            var _p = TimeRegion("EvalIfLateFolding")
            EvalIfFolding(&self.sc).run_late()
            RedeclMerge(&self.sc).run_late()
        }

        // Algebraic interfaces normalized to regular ones, after their leaves
        // resolve and before ChainBinding reads any interface's members.
        self._pass<InterfaceComposition>("InterfaceComposition")

        // Constraint partition, BEFORE ChainBinding. Desugar already ran in
        // the Expand phase (pure AST rewrite: inline bounds -> requires as
        // ConstraintExpr conjuncts), so requires_clause is canonical; this
        // sorts each conjunct into conformance constraints vs value
        // predicates and files the result in sc.bounds under its owner decl.
        // ChainBinding is a CONSUMER: what `x.draw()` on an `x: T` may bind
        // to is exactly what T's declaration promised, so the table has to
        // exist before it walks.
        self._pass<ConstraintExtraction>("Constraints")
        // Requirement lists and bounds are final from here: a conformance
        // that selects a partial specialization is tested, not assumed.
        self.sc.conformance_ready = true
    }

    /// Signature/shape checks: operator signatures, conformance
    /// declarations, const checks, eval usage. These poison nodes rather
    /// than hard-stopping independent errors should all surface in one
    /// compile. The first half, everything typing feeds: X and the checks
    /// on its result, through ConformanceChecking. It ends at Typed, the
    /// panic-set barrier (_stage_checks has the second half).
    priv fn _stage_typed_checks(self) -> bool {
        if self._already(SemaPhase::Typed) {
            return true
        }

        var _t = TimeRegion("Checks")
        self.sc.require_phase(SemaPhase::TypesResolved)
        if self._run != SemaRun::FrontDone {
            self.type_bodies()
            self._typed_checks_front()
            self._advance_run(SemaRun::FrontDone)
            // The phase stays TypesResolved: run_to's Typed gate then stops
            // here, and the driver's next run_to comes back for Conformance.
            if self.split_conformance {
                return true
            }
        }

        // The rows of every instance this TU names, from its calls' registered
        // instances (ExprTyper). Before the lowerings: ExtensionLowering's
        // witness calls are emitted against them.
        {
            var _p = TimeRegion("Conformance")
            ConformanceChecking(&self.sc).run()
        }

        self.sc.advance_phase(SemaPhase::Typed)
        return true
    }

    /// The typed checks up to the first that reads the body of a function
    /// called in another file, in schedule order. Its own step for an import
    /// cycle's lockstep (sema_lockstep): each TU of the group runs this before
    /// any goes on, because a callee whose body is not typed yet looks as if
    /// it keeps nothing it is given.
    pub fn type_bodies(self) {
        if self._run != SemaRun::TypesPreDone {
            return
        }

        self.sc.require_phase(SemaPhase::TypesResolved)
        var _deps = DepLogScope(unwrap!(self.sc.tu)->dep_log)
        // Every file of the group has its extensions' targets, and nothing
        // after T makes an extension or changes a target
        self.sc.ext_stable = true

        // The methods of an `@allocator` class or struct, and of
        // every `extend` of one, open the object's arena: after T, which
        // knows each extension's target; before X, which types the guards
        // as written statements.
        self._pass<ScopedArenaMethods>("ScopedArenaMethods")

        // An extend a visible `final extend` closes (SC393E). Reads T's
        // targets alone, through the index of extensions the file's later
        // lookups share (SemaContext::ext_stable)
        self._pass<FinalExtensionCheck>("FinalExtension")

        // Every attribute means something where it is written, or is an
        // error (unknown, misplaced, a bad argument, not yet supported).
        // Before X: an error here is reported beside, not after, the
        // diagnostics typing produces, and nothing reads an attribute it
        // has rejected (AttrFacts treats a bad `@align` as absent).
        self._pass<AttributeCheck>("AttributeCheck")

        // Where `ffi::ref<T>` / `ffi::mref<T>` may stand, and an override's
        // return against the C++ virtual's. Before ExprTyper: a
        // misplaced one is rewritten to its referee, so no call types
        // against a reference that is not there.
        self._pass<FfiRefReturnCheck>("FfiRefReturn")

        // Layout acyclicity. Runs before anything that needs a size:
        // LayoutPass will not terminate on a recursive type, and EmitPlan's
        // `complete` topological sort asserts on a cycle rather than
        // diagnosing one. This pass is where a by-value loop is reported.
        self._pass<TypeCycleCheck>("TypeCycle")

        // Operator declaration rules, BEFORE X: X's derived operators and
        // compound-assignment pairing assume shapes this pass has already
        // rejected (a compound operator with a result, both halves of a pair).
        self._pass<OperatorSignatureCheck>("OperatorSignature")

        // `op new` / static `op delete`, a class's own allocator, is
        // rejected (SC149E); the destructor's old `op delete` spelling is
        // S090E.
        self._pass<ClassAllocatorCheck>("ClassAllocator")

        // Where a type pack, a pack parameter and a pack-expanded variant may
        // appear. Before X: it reads only N's names and T's types, and an
        // enum it rejects is poisoned before any pattern or construction is
        // typed against its expansions.
        self._pass<PackChecking>("PackChecking")

        // Expression typing. After TypeCycleCheck because it asks for sizes
        // and layouts through the canonical store, and a by-value cycle has
        // to be reported before anything walks one.
        self._pass<ExprTyper>("ExprTyper")

        // ExprTyper assigns value categories inline (overload resolution
        // needs them mid-typing); this verifies that assignment is total and
        // ICEs on a typed expression without one.
        self._pass<ValueCategoryPass>("ValueCategory")

        // SC388W, held since Verify: every use is bound now, so each warning
        // carries the rename of its declaration and of those uses.
        self._pass<NamingFixIts>("NamingFixIts")

        // Runs late: it REQUIRES ExprTyper to be complete.

        self._pass<ShadowCheck>("ShadowCheck")

        // `var x = e` whose inferred type is nullable or a pointer, with no
        // shorthand to say so (Compiler/Spec/Nullables.md#declaration-shorthands). REQUIRES ExprTyper: it
        // reads only inferred slots. Before every lowering, so each decl it
        // sees was written by the user.
        self._pass<ShorthandLint>("ShorthandLint")

        // `f(b: 1, 3)`: a positional argument after a named one (SC521W)
        self._pass<ArgumentOrderLint>("ArgumentOrderLint")

        // A write to a by-value `for` binder that nothing reads afterwards:
        // it was meant for the element (SC275W). REQUIRES ExprTyper: reads
        // resolved uses, binder types and the iterable's IterKind.
        self._pass<ForCopyLint>("ForCopyLint")

        // A loop that writes a module static (OPT004R). REQUIRES ExprTyper:
        // reads resolved uses.
        self._pass<StaticLoopWriteLint>("StaticLoopWriteLint")

        // Loops quadratic by their form (OPT006W, -Wquadratic-loop). REQUIRES
        // ExprTyper: reads resolved members and types.
        self._pass<QuadraticLoopLint>("QuadraticLoopLint")

        // `var t = a[i..j]` that took a split subscript's place form and is
        // never written through (SC281W). REQUIRES ExprTyper: reads
        // SubscriptExpr::place_ctx and resolved_op.
        self._pass<RangeBindingLint>("RangeBindingLint")

        // A derived method with a CRTP hook's name and arity but other
        // parameter types: the base's `self.dyn()->hook(x)` still runs the
        // base's (SC278W). REQUIRES TypeResolve's signatures only; the
        // bodies are read for their dyn calls, not their types.
        self._pass<CRTPHookCheck>("CRTPHookCheck")

        // A bodiless free fn defined nowhere on its chain, beside a same-name
        // definition that differs only in pointer nullability or `const`: a
        // call that picks the declaration has nothing to link to (SC001W).
        // REQUIRES RedeclMerge's linked chains and TypeResolve's signatures.
        self._pass<BodilessNearMissCheck>("BodilessNearMissCheck")

        // Exhaustiveness and dead arms; writes MatchStmt / MatchExpr facts.
        // REQUIRES ExprTyper (pattern types, resolved heads, field slots).
        // Before ReturnPathCheck, which reads is_exhaustive.
        self._pass<PatternChecking>("PatternChecking")

        // Missing return on some path. REQUIRES ExprTyper: a call is a
        // terminator when its type is `!`. REQUIRES PatternChecking: match
        // coverage is MatchStmt::is_exhaustive.
        self._pass<ReturnPathCheck>("ReturnPath")

        // `const fn` / `@pure` bodies against their promise. REQUIRES
        // ExprTyper: it reads resolved declarations and operand types.
        // Before every lowering, so a user operator or a lowered call is
        // never mistaken for something the user wrote.
        self._pass<ConditionalExtensionCheck>("ConditionalExtensionCheck")
        self._pass<FnPurityCheck>("FnPurity")

        // Where a calling convention may stand. REQUIRES ExprTyper (X writes
        // is_generator); before every lowering, which mints functions (thunks,
        // a lowered closure's operator) that carry none.
        self._pass<CallConvCheck>("CallConv")

        // A pointer from an open allocator scope that visibly outlives it
        // (SC001W). REQUIRES ExprTyper: resolved callees and the types
        // of initializers. Before every lowering, so `@create` is the call it
        // stands for and nothing minted is mistaken for user code.
        self._pass<ScopeEscapeCheck>("ScopeEscape")

        // Unreachable code (SC003W), on the same divergence rule as
        // ReturnPath (FallThrough). Same REQUIRES; before every lowering, so
        // it warns only on code the user wrote.
        self._pass<ControlFlowAnalysis>("ControlFlow")

        // A script's top-level `jump!` that crosses a deferred binding's line
        // (Compiler/Spec/ScriptMode.md#control-flow). JumpLabelCheck's own frame rules ran in Verify;
        // this one asks which initializers are constant, a fact of X's types.
        {
            var _p = TimeRegion("ScriptJumps")
            JumpLabelCheck(&self.sc).run_script_jumps()
        }

        // `where` dispatch groups (where.mdx): what may be guarded, the
        // fallback, member agreement, unreachable and overlapping guards,
        // and the SC116E gates; files each group it passes for
        // WhereDispatchLowering. REQUIRES ExprTyper: guards are typed, and
        // `is_generator` is X's.
        self._pass<WhereGuardCheck>("WhereGuard")

        // Per-record lifecycle facts (copyable / movable / trivial) and the
        // rules about the lifecycle itself: one transfer ctor, no user
        // `op =`, base/derived category match, the virtual-destructor rule.
        // After ExprTyper only for schedule linearity; it reads declarations
        // and canonicals, never expression types. The instance is Sema's
        // member: MoveCheck below and the dump read the same memo.
        {
            var _p = TimeRegion("ClassLifecycle")
            self.lifecycle.run()
        }

        // A value of a type that cannot be destroyed: a local, field,
        // by-value parameter, return or temporary. REQUIRES ExprTyper
        // (expression types, selected callees) and ClassLifecycle (the
        // facts). Before every lowering, so it sees what the user wrote.
        self._pass<DestructibleCheck>("Destructible")

        // What each closure captures and how (closures.md, Capture Modes):
        // recorded on the ClosureExpr for MoveCheck, FinallyLowering and
        // EmitIR; a binding a named list or `||` leaves out is an error.
        // REQUIRES ExprTyper (bindings, types) and ClassLifecycle (a MOVE
        // capture is moved in).
        self._pass<ClosureCaptures>("ClosureCaptures")
        self._advance_run(SemaRun::BodiesTyped)
    }

    /// The typed checks after type_bodies and before ConformanceChecking, in
    /// schedule order.
    priv fn _typed_checks_front(self) {
        // A generator, or a closure capturing by pointer, kept past the life
        // of what it borrows (SC001E). REQUIRES ExprTyper: resolved callees,
        // `is_generator` and arg_map; ClosureCaptures: each closure's pointer
        // captures, both in every TU of the import cycle (type_bodies).
        // Before every lowering, which rewrites receiver temporaries and
        // `for` headers.
        self._pass<GeneratorEscapeCheck>("GeneratorEscape")

        // `@move` arguments: movability, and use-after-move over each body.
        // REQUIRES ExprTyper complete (promoted callees, typed arguments) and
        // ClassLifecycle (movability).
        self._pass<MoveCheck>("MoveCheck")

        // A value owning memory from an allocator scope or an object's
        // arena that leaves it by value, and a field of an arena record
        // changed or moved from outside its arena (SC368E). REQUIRES
        // MoveCheck (move_sites) and ClassLifecycle (which types own
        // memory); before every lowering, so it sees what the user wrote.
        self._pass<ArenaEscapeCheck>("ArenaEscape")

        // Default member initializers read only fields built before them.
        // REQUIRES N's bindings (a bare sibling in a default is a field).
        // pub/priv/prot on every member reference, constructor and nested
        // type (module-wide: a file's functions see its classes' privates).
        // The emitted C++ is all public, so this is the only check.
        // REQUIRES X's selections (the overload, the constructor).
        self._pass<AccessCheck>("AccessCheck")

        // `@deprecated`: a warning at every use. REQUIRES X's selections
        // (the overload, the constructor, the operator), as AccessCheck.
        {
            var _p = TimeRegion("DeprecatedUses")
            AttributeCheck(&self.sc).run_uses()
        }

        self._pass<InitCheck>("InitCheck")

        // Base initializers (`Base::Base(self, ...)`): where one may be, and
        // that every base needing one gets one. REQUIRES X's callee
        // bindings. Before CtorInitCheck, which skips the statements it
        // admits.
        self._pass<BaseInitCheck>("BaseInitCheck")

        // A const field is initialized exactly once, in its record's
        // constructor, before `self` is used as a whole; the statement that
        // initializes the last one is where the body is cut (ci_split, for
        // CtorInitLowering). REQUIRES N's bindings and X's types (a `-> !`
        // call ends a path). Before FeatureGate, which stays last.
        self._pass<CtorInitCheck>("CtorInitCheck")

        // A constant index past a fixed array's extent (SC291E). REQUIRES
        // X's types; after CtorInitCheck, whose SC176E says the same of an
        // element write that builds a field and poisons that subscript.
        self._pass<ArrayIndexCheck>("ArrayIndex")

        // A lane vector by value across a CPU-level boundary.
        // REQUIRES X's types (a call's callee, a held field's type).
        self._pass<LaneLevelCheck>("LaneLevel")

        // `@target`: its string and placement, and every call, operator and
        // function value that reaches a function built with it.
        // REQUIRES X's callees and operators.
        self._pass<TargetCheck>("TargetAttr")

        // Where a runtime-shaped record may be held by value (SC412E).
        // REQUIRES resolved types (its shape is read from its fields').
        self._pass<RuntimeShapeCheck>("RuntimeShape")
    }

    /// The second half of the checks, past the panic-set barrier: every
    /// TU this one reaches through imports is Typed and its sets are solved
    /// (or, with no driver table, this TU's are solved here).
    priv fn _stage_checks(self) -> bool {
        if self._already(SemaPhase::Checked) {
            return true
        }

        var _t = TimeRegion("LateChecks")
        self.sc.require_phase(SemaPhase::Typed)

        // Panic effects (Compiler/Spec/Panic.md#effect-sets, §3.1): unhandled calls, declared sets,
        // `main`, the payload rules, try/catch arms. REQUIRES the solved
        // sets (EffectPropagation, at the barrier) and X's callee bindings.
        // Before FeatureGate, which stays last.
        self._pass<PanicEffectChecking>("PanicEffect")

        // What a program handler (`@handler(oom)`, `@handler(crash)`,
        // `@handler(signal)`) reaches: no recursion, no allocation; and, on
        // a target with no operating system, the handlers the program needs
        // for what its entry point reaches. REQUIRES X's callee bindings in
        // this TU and in every TU it imports, which the barrier gives.
        self._pass<HandlerCheck>("HandlerCheck")

        // Every call of an `@always_inline` function can be inlined: no
        // body, dispatch, recursion (ReachWalk). REQUIRES X's callee
        // bindings in every TU this one imports, as HandlerCheck.
        self._pass<AlwaysInlineCheck>("AlwaysInline")

        // A list literal over a value-parameter extent, counted at each live
        // instance (SC079E). REQUIRES ArrayIndexCheck's records of every TU
        // this one imports and Conformance's live instances.
        self._pass<ExtentInstanceCheck>("ExtentInstances")

        // An object with a mixin base cast down to a class it is no part of.
        // REQUIRES CastTyping's records of every TU this one imports,
        // ClosureCaptures and Conformance's live instances.
        self._pass<MixinObjectCheck>("MixinObjects")

        // Last: well-typed constructs the lowerings cannot render yet. An
        // error here keeps the schedule out of the lowerings, which ICE on
        // them, and that matters under --type-check-only too.
        // What an eval context may hold (Compiler/Spec/Eval.md#evalusagechecking): REQUIRES X's callee
        // bindings and iter_kind. Before FeatureGate, which stays last.
        self._pass<EvalUsageChecking>("EvalUsage")
        self._pass<FeatureGateCheck>("FeatureGate")

        // --no-unsafe / --no-fp / --no-ffi / --cmax-* and friends: the user's
        // own files only, over the tree as written (before any lowering).
        self._pass<FlagGates>("FlagGates")

        // Decision trees for every match. Last: it reads PatternChecking's
        // facts and reports (SC116E) the two tests it cannot render, and an
        // error anywhere above keeps the schedule out of the lowerings.
        // --print-sema shows the trees.
        self._pass<PatternCompilation>("PatternCompilation")

        self.sc.advance_phase(SemaPhase::Checked)
        return true
    }

    /// For a tool that reads ADT layouts (kals' hover) of a TU whose errors
    /// kept the lowerings out: runs EnumLayoutLowering, which touches no
    /// body and is what EnumLayoutQuery answers from, and gives every `T?`
    /// its record. The tree is left partly lowered, so the caller discards
    /// it afterwards. A TU that stopped, or has not reached Checked, is
    /// left as it is.
    pub fn lay_out_adts_for_tool(self) {
        if self._run == SemaRun::Stopped || self.sc.phase != SemaPhase::Checked {
            return
        }

        self.sc.begin_lower(LowerStep::ImplicitConv)
        self.sc.begin_lower(LowerStep::VariantInit)
        self._lowering<EnumLayoutLowering>("EnumLayoutLowering")
        NullableTypeLowering(&self.sc).lower_types_for_tool()
    }

    /// Desugar/lowering pipeline (ASTWriter passes). Order within this
    /// stage matters pairwise and is owned HERE, in one visible list
    /// not in comments scattered across pass files.
    priv fn _stage_lowerings(self) -> bool {
        if self._already(SemaPhase::Lowered) {
            return true
        }

        // No stage region: the driver opens "Lower" around this, and a
        // nested one would only repeat it (Lower.Lowerings.X).
        self.sc.require_phase(SemaPhase::Checked)

        // Storage facts of array locals, read by EmitIR: a runtime array's
        // known extent (ExtentFold), then a dead default initialisation
        // (InitElision), which reads the fold. First: both read the tree as
        // written, before any lowering rewrites a `for` or a subscript.
        self._pass<ExtentFold>("ExtentFold")
        self._pass<InitElision>("InitElision")

        // A field's value typed for several number types becomes one
        // expression. Ahead of every lowering: each has to meet them all.
        self._pass<FieldForm>("FieldForm")

        // The head of the stage is VariantInitLowering, then
        // EnumLayoutLowering, then ExprBodyDesugar, FieldInitLowering,
        // CtorInitLowering and CopyMoveLowering, then ScriptLowering,
        // PanicLowering and FinallyLowering, and the rest after them.
        //
        // Before everything: an implicit conversion through an extension's
        // `op as` becomes the cast it stands for. X's record of it is keyed
        // by the expression node, and every pass below may replace nodes.
        self._lowering<ImplicitConvLowering>("ImplicitConvLowering")

        // Then: a variant construction becomes the node EmitIR renders: a
        // VariantInitExpr, or for a plain enum's `.V` the enumerator's name,
        // from the facts X recorded on the node it was written as. Before any
        // pass rebuilds an initializer or a chain, which would lose them, and
        // so every pass below sees one node kind for it (SequenceLowering
        // orders its payload).
        self._lowering<VariantInitLowering>("VariantInitLowering")

        // Second: every ADT enum gets its layout record, the one a
        // VariantInitExpr is built through (a variant constructor per
        // variant). Before every body rewrite: every later pass and EmitPlan
        // must see the record's members: MatchLowering and OperatorLowering
        // (an ADT's `==`) read and test values through its query surface,
        // EnumLayoutQuery, which answers from them. The pass touches no body
        // and VariantInitLowering reads nothing it builds, so neither feeds
        // the other; placing it second means every pass from here on sees
        // both the constructions and the record that renders them.
        self._lowering<EnumLayoutLowering>("EnumLayoutLowering")

        // Third: `fn f() -> T = e` becomes `{ return e }`, so every pass below
        // sees an ordinary block: SequenceLowering hoists into statements,
        // and an expression body has no statement position to hoist into.
        self._lowering<ExprBodyDesugar>("ExprBodyDesugar")

        // Each `where` group becomes one function testing the guards in
        // order and calling its candidates. After ExprBodyDesugar, so every
        // candidate body and the dispatcher are blocks; before every other
        // body rewrite, so each of them meets ordinary functions and the
        // guards as ordinary `if` conditions, and before CopyMoveLowering,
        // which casts the forwarded MOVE parameters this pass records.
        self._lowering<WhereDispatchLowering>("WhereDispatchLowering")

        // A function with a `void` parameter forwards to a twin without it,
        // and a zero-sized argument for a `void` parameter becomes the unit.
        // After WhereDispatchLowering, so every function is an ordinary
        // block and no `where` member is left; before CopyMoveLowering,
        // which casts the forwarder's MOVE arguments this pass records, and
        // before every other body rewrite, so each meets two ordinary
        // functions.
        self._lowering<ZstParamLowering>("ZstParamLowering")

        // Fourth: a field's initializer becomes a constant on the field or the
        // body of a member function its C++ default calls. Clang takes no
        // statement expression at class scope; from here on every pass meets
        // the initializer as an ordinary `return`.
        self._lowering<FieldInitLowering>("FieldInitLowering")

        // A constructor that initializes a const field is cut into its
        // S_pre and S_post blocks at CtorInitCheck's frontier. Here, before
        // any pass inserts a statement: the frontier is a statement COUNT,
        // true of the tree as checked and of nothing a later pass builds.
        self._lowering<CtorInitLowering>("CtorInitLowering")

        // A by-value parameter of a function that opens an allocator scope
        // for its body is moved into a local after the guards, so it dies
        // before the scope closes. After CtorInitLowering: the cut counts
        // the statements as checked. Before CopyMoveLowering, which casts
        // the move this pass records.
        self._lowering<ScopedParamLowering>("ScopedParamLowering")

        // Fifth: a MOVE value passed, initialized from, assigned or returned
        // is cast to `T&&` at each site MoveCheck recorded. Before any pass
        // rebuilds an expression, which would drop the node the record names;
        // SequenceLowering leaves the cast in place, a cast of a name being
        // pure.
        self._lowering<CopyMoveLowering>("CopyMoveLowering")

        // A `void` call whose value is used gets the unit after it, and a
        // `void` function returns no unit (UnitLowering). After
        // CopyMoveLowering, whose casts stay on the argument nodes it keeps;
        // before every pass that rebuilds bodies, so each meets a `void`
        // value only as a name, `()` or a statement expression.
        self._lowering<UnitLowering>("UnitLowering")

        // A script's top-level statements become a synthesized `main`, its
        // deferred bindings `T?` storage that main assigns at their lines
        // (Compiler/Spec/ScriptMode.md). After CopyMoveLowering: the `e as T&&` cast it put on
        // a moved initializer moves into main with the initializer. Before
        // FinallyLowering, which lowers the `finally` this pass mints to
        // tear the globals down; before the nullable block, which lowers the
        // `g?` tests and narrowed reads it builds and gives each `T?` it
        // mints its record; before every pass that rebuilds bodies, to which
        // main is then an ordinary function.
        {
            var _p  = TimeRegion("ScriptLowering")
            var _ma = self._arena_total()
            ScriptLowering(&self.sc, self.sc.script_root).run()
            self._arena_note("L:ScriptLowering", _ma)
        }

        // A panic is a returned value (Compiler/Spec/Panic.md#paniclowering): each panicking
        // function's signature becomes `Panic<T, E...>`, `return` / `panic`
        // build it, a panicking call is held and tested in a statement
        // expression where it sat, and `try` / `catch` become tag compares
        // with label!/jump!. After ScriptLowering, so a script's main is an
        // ordinary body; after CopyMoveLowering, whose `T&&` casts sit in
        // the arguments it holds. Before FinallyLowering, which then meets
        // every jump and return made here as an ordinary exit; before
        // LabelLowering (an arm's `break L` is lowered with every other);
        // before CallLowering and SequenceLowering, which order the held
        // call's arguments like any call's (a panic result is the one
        // record result SequenceLowering sequences).
        self._lowering<PanicLowering>("PanicLowering")

        // A `finally` becomes a record in the function body whose destructor
        // is its body, and a local of it. After CopyMoveLowering, whose
        // `T&&` cast wraps a node this pass rewrites in place; before every
        // other body rewrite, so each of them meets the body as a method
        // body (tuples, operators, f-strings, calls, receivers, sequencing).
        self._lowering<FinallyLowering>("FinallyLowering")

        // A tuple literal becomes its record's initializer, an index step
        // the field it names, a destructuring one local per binder. After
        // CopyMoveLowering, whose `T&&` cast stays on the destructured
        // value; before OperatorLowering, so an operator on `t.0` sees a
        // field path.
        self._lowering<TupleLowering>("TupleLowering")

        // `x ?? y` -> `if x? => x else y`, `x?.m`, `unwrap!(x)`, `a === b`
        // and a `match` on a `T?` likewise, each read after its test marked
        // narrowed (Compiler/Spec/Nullables.md#lowering-passes step 1). Before MatchLowering, which
        // lowers the match left on the value with PatternCompilation's tree. Before OperatorLowering: `===`'s `==` may be a user
        // `op ==`, recorded by typing and lowered there. Before NullTestLowering and
        // NarrowedAccessLowering, which lower the test and the marked read it
        // builds; after CopyMoveLowering, whose moves it binds as operands.
        self._lowering<CoalesceLowering>("CoalesceLowering")

        // Every null test (`x?`, `x == null` and its spellings) -> a call of
        // the Null's `is_null()` (Compiler/Spec/Nullables.md#lowering-passes step 2). After
        // EnumLayoutLowering, which mints `is_null()`; before
        // NullableTypeLowering, so the operand is still a NullableType to
        // classify and a compared `null` is dropped before it becomes a
        // record; before OperatorLowering, which would leave a `x == null`
        // with a record operand for EmitIR to ICE on.
        self._lowering<NullTestLowering>("NullTestLowering")

        // Every read the nullness analysis narrowed -> `x.__value()`, the
        // unchecked accessor (Compiler/Spec/Nullables.md#lowering-passes step 3). After CopyMoveLowering:
        // a `x as T&&` it put around a narrowed `x` then moves the VALUE.
        // After EnumLayoutLowering, which mints `__value()`. Before
        // NullableTypeLowering: the receiver it restores is the `T?`, still a
        // NullableType there. Free against NullTestLowering (a test's operand
        // is never narrowed); after it, as §5 lists them.
        self._lowering<NarrowedAccessLowering>("NarrowedAccessLowering")

        // Every read, write and update of an `atomic T` place -> a backend
        // helper's call. After NarrowedAccessLowering and every pass above
        // it, which still make places and assignments (a `finally` body, a
        // tuple assignment, the arm of a `?.`). Before OperatorLowering,
        // which lowers an enum's operator in the loop of a compound
        // assignment, and before SequenceLowering, which orders the helper
        // calls' operands as any call's.
        self._lowering<AtomicLowering>("AtomicLowering")

        // `T?` -> `::builtin::Null<T>`, and `null` -> its null (Compiler/Spec/Nullables.md
        // §5). After CopyMoveLowering: a transfer is decided from the value's
        // lifecycle, which ClassLifecycle answers for `T?` from T; the minted
        // record instance has no facts yet. Before OperatorLowering. The last
        // nullable pass: CoalesceLowering, NullTestLowering and
        // NarrowedAccessLowering above it still see NullableType.
        self._lowering<NullableTypeLowering>("NullableTypeLowering")
        self._lowering<OperatorLowering>("OperatorLowering")

        // An f-string becomes one FmtBuf and straight-line puts. After
        // OperatorLowering (a hole may hold a user operator); before
        // StringLowering (a plain `string` literal inside a hole is still a
        // literal here). Everything it mints is pure or single-use, so its
        // position relative to SequenceLowering is free.
        self._lowering<FStringLowering>("FStringLowering")

        // Defaults and named/packed arguments become one positional list in
        // parameter order. Before SequenceLowering: a default thunk's call is
        // an impure argument, and it is ordered with the rest there.
        self._lowering<CallLowering>("CallLowering")

        // `for x in xs` becomes a `while` over a once-evaluated iterable.
        // Before ExtensionLowering: a user `op in` declared in an extension is
        // called here through a chain, and that pass makes it the free call.
        // Before SequenceLowering and ListLiteralLowering, which order and
        // render what this pass binds.
        self._lowering<IterLowering>("IterLowering")

        // A range used as a value becomes its Range record. After IterLowering,
        // which consumed the ranges written as a loop's iterable; a subscript's
        // range index is a slice and is left for SliceLowering.
        self._lowering<RangeLowering>("RangeLowering")

        // Every match becomes labels, gotos and switches over a once-
        // evaluated scrutinee, rendering PatternCompilation's tree. After
        // IterLowering and RangeLowering; before SequenceLowering (which
        // orders the scrutinee local this binds) and StringLowering (a
        // string pattern's literal is still a literal here).
        self._lowering<MatchLowering>("MatchLowering")

        // `break L` / `continue L` become gotos past the loop / to the end
        // of its body. After IterLowering (it keeps labels on the loops it
        // mints) and MatchLowering (an arm's `break L` moves with the arm).
        self._lowering<LabelLowering>("LabelLowering")

        // An extension member call becomes the free call: the receiver goes in
        // front of the placed arguments. Before SequenceLowering, which orders it.
        self._lowering<ExtensionLowering>("ExtensionLowering")

        // Argument order: after OperatorLowering (operators are calls now),
        // before ListLiteralLowering (a hoisted slice literal is marked
        // Extended here and gets its backing there).
        self._lowering<SequenceLowering>("SequenceLowering")

        // The order is in the tree now: no node C++ evaluates in an
        // unspecified order has two effectful operands (an ICE otherwise),
        // and from here a pass that mints one ICEs at the mint
        // (LowerSynth::_mint_check). The passes below mint only calls with
        // at most one effectful operand: ListLiteralLowering's Slice /
        // Vector constructors and StringLowering's string constructor.
        self._lowering<SequenceCheck>("SequenceCheck")

        // After OperatorLowering: a list literal can be an operand of a user
        // operator, and this pass builds constructor calls that must not be
        // re-read as operator nodes.
        self._lowering<ListLiteralLowering>("ListLiteralLowering")

        // Last: a literal is pure until it is a constructor call, and
        // SequenceLowering must not hoist every `"hi"` argument into a local.
        self._lowering<StringLowering>("StringLowering")

        // After them: a zero-sized field read, pointer step and type query become
        // core nodes and named helpers (Compiler/Spec ZeroSizedTypes). Every
        // chain a lowering minted is final by now, and a user operator is a
        // call, so a pointer operator left here is the builtin one.
        self._lowering<ZstLowering>("ZstLowering")

        // Inference: const / pure (in the emitted code only with
        // -finfer-purity) for the functions that keep the promise
        // unwritten, by FnPurityCheck's own rules, as a greatest
        // fixpoint over this TU's call graph (callees in TUs already done
        // count with their verdict). Then, with or without it, the
        // termination proof of every function with a level: the C++
        // attribute is `willreturn`. On the lowered tree, so every call and
        // loop a lowering minted is judged; BEFORE ParamPassInference, which
        // must leave an inferred-const function's record parameters by
        // value. Writes FunctionDecl::inferred_purity and purity_proof, read
        // by codegen.
        {
            var _p = TimeRegion("PurityInference")
            var pi = FnPurityCheck(&self.sc)
            pi.settle(self.sc.infer_purity_on())
            purity_inferred_const()->fetch_add(pi.n_const as u64)
            purity_inferred_pure()->fetch_add(pi.n_pure as u64)
            purity_unproven_loop()->fetch_add(pi.n_lost_loop as u64)
            purity_unproven_call()->fetch_add(pi.n_lost_call as u64)
            purity_can_crash()->fetch_add(pi.n_crash as u64)
        }

        // A by-value COPY record parameter the body never mutates is passed
        // as `const T&` and warned to say `const`. After every
        // lowering that can use a parameter: the tree it reads is the one
        // EmitIR renders, so a use a lowering mints (a move, an operator's
        // method call) is seen. Writes ParamDecl::inferred_const, which only
        // codegen reads.
        self._lowering<ParamPassInference>("ParamPassInference")

        // Last: a runtime array becomes its storage, its owner and named
        // helpers. After the two inferences, which judge the declaration and
        // the uses the program wrote: nothing minted here writes, moves or
        // calls anything those do not, and the helpers are bound to no
        // declaration either could read.
        self._lowering<RuntimeArrayLowering>("RuntimeArrayLowering")

        // A jump out of an expression with temporaries is routed over a
        // label ahead of its statement. On the final operands: a temporary
        // any lowering mints or moves is seen.
        self._lowering<JumpPadLowering>("JumpPadLowering")

        // The witness members a tuple or an enum with payloads has no member
        // for, built as Kairo on their rows for EmitWitness to print. After
        // every lowering: the bodies are already the form codegen renders,
        // and no pass rewrites them. Each TU builds the rows it sees whose
        // enum is laid out.
        self._lowering<WitnessBodyLowering>("WitnessBodyLowering")

        self.sc.end_lowerings()

        // Every generic ADT instance gets the layout C++ will pick for it,
        // predicted, for codegen to pin with static_asserts. After every
        // lowering: an instance a lowering mints (a `T?`'s record) is in
        // the registry by now.
        {
            var _p  = TimeRegion("EnumLayoutSweep")
            var _ma = self._arena_total()
            EnumLayoutQuery(&self.sc).sweep()
            self._arena_note("L:EnumLayoutSweep", _ma)
        }

        // A record whose declared field order wastes padding (OPT003W).
        // After the sweep: every ADT it may hold is laid out, so a payload
        // and a field of ADT type both have a size.
        self._pass<FieldOrderLint>("FieldOrderLint")

        // `using Base::name;` for merged base overloads C++ would hide is
        // InterfaceEmitter::_base_usings: a property of the class
        // definition, written where it is spelled, so no pass here.
        self.sc.advance_phase(SemaPhase::Lowered)
        return true
    }

    /// M1: instance enumeration (Compiler/Spec/Generics.md#decisions/D4). Creates nothing new of its
    /// own: T, X, the reach, the lang records and the lowerings minted every
    /// instance into the build-wide registry already, each appended to its
    /// worklist. M1 drains that worklist to the fixpoint: every LIVE entry
    /// (one a use needs) whose reach is not walked yet, in mint order, has
    /// its body's uses minted, linked and bound-checked, until a walk makes
    /// nothing new live (ConformanceChecking::discover). Each TU's checks
    /// already ran the same fixpoint before the Typed barrier, where its
    /// diagnostics belong; this drain finds nothing unless something after
    /// them made an instance live, and is what guarantees the invariant
    /// "every live instance's reach is in the registry" past this point.
    ///
    /// Homing needs nothing more from M1: an entry's home is its first
    /// namer (D3, `home_fid`, fixed at mint), and EmitPlan reaches an
    /// instance no tree names through the `reached` edge the walk recorded.
    priv fn _stage_mono_collect(self) -> bool {
        if self._already(SemaPhase::MonoCollected) {
            return true
        }

        var _t = TimeRegion("Collect")
        self.sc.require_phase(SemaPhase::Lowered)
        ConformanceChecking(&self.sc).discover()
        self.sc.advance_phase(SemaPhase::MonoCollected)
        return !self._hard_stop()
    }

    /// M2: instance facts (Compiler/Spec/Generics.md#decisions). Nothing re-types a generic body per
    /// instance: each enumerated instance's facts come from substituting its
    /// arguments into what its bounds declare, predicted here and pinned or
    /// selected in C++. The ADT layout is EnumLayoutQuery::sweep at the end
    /// of the lowerings; lifecycle and rows are computed where the
    /// instance becomes live. Panic facts are here: each live
    /// instance's result and the panic results its body names, formed at its
    /// arguments (PanicInstances), then swept again so the new results have
    /// their element ids. Not a build-wide sync point: it runs per TU, in
    /// DAG order, and writes only the locked registry, like every other
    /// stage that mints.
    priv fn _stage_mono_instantiate(self) -> bool {
        if self._already(SemaPhase::Complete) {
            return true
        }

        var _t = TimeRegion("Instantiate")
        self.sc.require_phase(SemaPhase::MonoCollected)
        if PanicInstances(&self.sc).run() {
            EnumLayoutQuery(&self.sc).sweep()
        }

        // Witness bodies for the rows recorded after the lowerings (M1's
        // discover, PanicInstances) and those whose enum was not laid out
        // then: codegen freezes the registry after this stage.
        WitnessBodyLowering(&self.sc).build()

        self.sc.advance_phase(SemaPhase::Complete)
        // tree is final from here: other TUs may share facts read off it
        if self.sc.tu != &null {
            // MemberLookup reads a finished file's extensions from here
            unwrap!(self.sc.tu)->extension_decls.clear()
            if !unwrap!(self.sc.tu)->no_extensions {
                extension_decls_in(self.sc.tu, &unwrap!(self.sc.tu)->extension_decls)
            }

            __builtin_atomic_store(
                &unwrap!(self.sc.tu)->sema_complete,
                1 as u8,
                MemoryOrder::Release,
            )
        }

        return !self._hard_stop()
    }
}
