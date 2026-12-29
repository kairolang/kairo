/// --- The Kairo Project --------------------------- Sema/SemaContext.k --- ///
///
/// Durable shared state for all sema passes. Passes borrow a
/// *SemaContext; only the Sema driver (Sema.k) constructs one.
///
///   Structural rule (why this exists as a separate class): the driver must
///   import every pass to schedule them. If passes took *Sema, every pass
///   would import the driver and the driver imports every pass an import
///   cycle hub at the worst possible place. Passes import THIS file and
///   never see the driver.
///
///   Composition, not wrapping: SemaContext HOLDS obs<ASTContext>; it does
///   not forward its API. Reach through sc->ctx for AST services. The only
///   conveniences duplicated here are the ones every pass touches on every
///   node (diag, imm lookups, phase asserts).
///
///   Phase: LOWER (shared by all)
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
ffi "c++" import "llvm/ADT/MapVector.h"
ffi "c++" import "llvm/Support/xxhash.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::Context::ASTContext::ASTContext
import AST::Context::CanonicalTypes::CanonicalTypeStore
import AST::Context::DeclContext::DeclContext
import AST::Context::DepLog::DepLog
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::InstantiationRegistry::{
    BuiltValue,
    ConformanceRow,
    InstanceEntry,
    InstantiationRegistry,
    PartialOracle,
    PartialQuestions,
    SpecUnsetRead,
    ValueOracle,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_generic_params,
    decl_instantiated,
    decl_instantiated_from,
    decl_is_instance,
    decl_name,
    decl_name_tok,
    decl_only_forward,
    eval_stmt_decls,
}
import AST::LangItems::{
    WellKnownDecls,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    AdtRole,
    EnumDecl,
    EvalBlockDecl,
    ExtensionDecl,
    FunctionDecl,
    GenericParamDecl,
    ImportDecl,
    ModuleDecl,
    SpecKind,
    StructDecl,
    VisibilityGroupDecl,
}
import AST::Node::Expressions::ConstraintExpr
import AST::Node::Program::TopLevelKind
import AST::Node::Types::{
    GenericParamType,
    PackExpansionType,
}
import AST::PrimitiveLimits::PrimLimit
import AST::VisibilityFacts::{
    is_library_tu,
    reexports_to,
}
import Command::FlagRegistry::{
    DEFAULT_MAX_CONST_EVAL_DEPTH,
    DEFAULT_MAX_CONST_EVAL_STEPS,
}
import Config::CodeGen::UnmatchedPolicy
import Config::Invocation::CompilerInvocation
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::DiagBuilder::DiagBuilder
import Lexer::Immediate::ImmediateTable
import Location::SourceRange::SourceRange
import Sema::Check::ConstraintSet::ConstraintSet
import Sema::Expand::EvalBranches::EvalBranchTable
import Sema::Foreign::BuiltinImport::BuiltinImport
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Lower::LowerStep::LowerStep
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::ResolutionState::ResolutionState
import Sema::Resolve::ResolutionTrace::ResolutionTrace
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr

/// MemberLookup's extension index for one TU: canonical target -> the
/// `extend` blocks on it. MemberLookup builds and reads it; it lives here so
/// every MemberLookup of a TU can share one (SemaContext::ext_stable).
///
/// MapVector, in walk order: a call only the instance can resolve takes its
/// candidates from every target (MemberLookup::extension_members_named), and
/// the unit's text lists their bodies in that order. A map keyed by address
/// gives another text, and so another object key, in each run
pub class ExtensionIndex {
    /// record decl (canonical link) -> extensions targeting it. A key not in
    /// split_decl holds EVERY resolved extension on it, seen or not, in walk
    /// order, with fid_by_decl beside it; MemberLookup::_split then keeps the
    /// seen ones here and moves the rest to hidden_by_decl. Every key exists
    /// from the build on, so a split never inserts here: pointers the lookups
    /// hand out into these values stay valid.
    pub var by_decl:     llvm::MapVector<u64, [*ExtensionDecl]>
    pub var fid_by_decl: llvm::DenseMap<u64, [u32]>
    pub var split_decl:  llvm::DenseSet<u64>
    /// The same for canonical non-record targets (MemberLookup::_type_key).
    pub var by_type:     llvm::MapVector<u64, [*ExtensionDecl]>
    pub var fid_by_type: llvm::DenseMap<u64, [u32]>
    pub var split_type:  llvm::DenseSet<u64>
    /// The extensions of a split key this TU does not see
    /// (extension_visible): only read for the "import it to use it" note.
    pub var hidden_by_decl: llvm::MapVector<u64, [*ExtensionDecl]>
    pub var hidden_by_type: llvm::MapVector<u64, [*ExtensionDecl]>
    /// Unseen extensions whose target T has not resolved yet (their file is
    /// checked after this one): matched by the target's spelled leaf.
    pub var hidden_unresolved: [*ExtensionDecl]
    pub var built:             bool             = false
    /// A resolved block of the walk is a `final extend`
    /// (MemberLookup::any_closing_extension).
    pub var closing: bool = false

    fn ExtensionIndex(self) { }

    @move fn ExtensionIndex(self, other: Self) = default
}

/// Where the TU is in the Compiler/Spec/Pipeline.md pipeline. Monotonically
/// advanced by the driver; passes ASSERT their preconditions against
/// it instead of trusting the schedule ("one error, one home" only
/// works if phase order is enforced, not hoped for).
///
///        P -> I -> E -> V -> N -> T -> checks -> lowerings -> M1 -> M2
pub enum SemaPhase derives u8 {
    /// Parse done: AST built, dc_symbols frozen, out_of_line collected.
    Parsed = 0,
    /// Phase I done: import_overlay built; TU is self-contained.
    ImportsResolved,
    /// Phase E done: surface normalization applied (requires-desugar; later
    /// macro expansion + eval). Pure AST->AST; runs before N/T so name and
    /// type resolution see canonical syntax. Needs nothing past Parsed.
    Expanded,
    /// Phase V done: structural verification over the expanded tree
    /// (break/continue context, label sanity things that are plainly
    /// illegal without needing names or types). Pure reads, no rewrites.
    Verified,
    /// Phase N done: redecl chains linked, out_of_line attached, every
    /// non-dependent ident bound (resolved_decl set).
    NamesResolved,
    /// Phase T done: every non-dependent Type node canonical.
    TypesResolved,
    /// The checks through ConformanceChecking done: X's types and callee
    /// bindings are final. THE barrier for panic sets (Compiler/Spec/Panic.md#declared-sets): the
    /// driver takes every TU of an import cycle (just this one when there is
    /// none) here before any of them goes on, and EffectPropagation solves
    /// their sets at once (Compiler/Spec/Pipeline.md, "The Typed barrier").
    Typed,
    /// Signature/shape checks done (operator signatures, conformance
    /// declarations verified, const checks).
    Checked,
    /// Desugar/lowering passes done (extends folded+lowered, match/panic/
    /// eval lowerings applied). Tree is codegen-shaped except generics.
    Lowered,
    /// M1 done: every instance minted so far is enumerated (Compiler/Spec/Generics.md#m1-enumeration).
    MonoCollected,
    /// M2 done: this TU's instance facts computed (Compiler/Spec/Generics.md#decisions). Not a
    /// build-wide sync point: later TUs still mint into the registry.
    Complete,
}

/// The state every pass borrows. One per TU per sema run.
///
/// \par What lives here vs elsewhere
///   here:        phase, options, diag handle, lang items, resolution state.
///   ASTContext:  arenas, interner, tokens, source mgmt (AST-domain).
///   GlobalDisambig: the canonical type store   BUILD-wide, not TU-wide,
///                because type identity is a pointer comparison and pointers
///                only compare inside one uniquing domain.
///   nodes:       ALL inter-pass results (resolved_decl links, canonical
///                slots, poison bits, redecl chains). Passes communicate
///                through the AST and registries, NEVER through each other.
///
/// Sema-relevant toggles, snapshotted from CompilerInvocation at
/// SemaContext construction. Passes read sc->opts, never reach into
/// ci raw flags this gives tests a way to toggle behavior without
/// assembling a full invocation, and gives flags exactly one
/// deserialization point (same rule as LangOptions itself).
///
///        Tri-state convention matches LangOptions: -1 unset (profile
///        default applies), 0 off, 1 on. Resolve through on().
pub class SemaOptions {
    pub var implicit_conv:     i32 = -1 ///< allow implicit conversions.
    pub var cxx_implicit_conv: i32 = -1 ///< C++'s implicit conversions at a crossing (off).

    /// Longest chain of alias-through-alias expansions T will follow before
    /// giving up (--cmax-type-alias-depth). NOT a tri-state: a positive count,
    /// already defaulted by the flag parser. Separate from the resolution
    /// stack's scope-depth cap because an alias chain is the one structure a
    /// user can make arbitrarily long by accident (a chain of re-exports) and
    /// wants to tune without loosening every other nesting limit.
    pub var max_type_alias_depth: i32 = 64

    /// What one value Sema computes may run (--cmax-const-eval-steps,
    /// --cmax-const-eval-depth).
    pub var max_const_eval_steps: i32 = DEFAULT_MAX_CONST_EVAL_STEPS
    pub var max_const_eval_depth: i32 = DEFAULT_MAX_CONST_EVAL_DEPTH

    pub var unmatched:     UnmatchedPolicy = UnmatchedPolicy::Trap ///< what a match does with an undeclared value; MatchLowering reads it.
    pub var adt_unmatched: UnmatchedPolicy = UnmatchedPolicy::Unreachable ///< the same for an ADT tag no variant has (CodeGenOptions::adt_tag_policy).

    /// ### language gates and declaration limits (FlagGates reads these)
    /// Defaults are "off" / unlimited so a hand-built SemaOptions (tests that
    /// skip load) never trips a gate; load() applies the real defaults.

    pub var no_unsafe: bool = false ///< --no-unsafe or -fno-unsafe.
    /// The C++ this build compiles has exceptions (LangOptions::cxx_exceptions):
    /// a `catch e: cxx::...` arm needs them (Compiler/Spec/Panic.md#c-exception-arms).
    pub var cxx_exceptions: bool = true
    pub var unwind_all:     bool = false ///< -funwind: no Kairo function is spelled noexcept (but @no_unwind).
    pub var infer_purity:   bool = true ///< Off with -fno-infer-purity: FnPurityCheck::settle infers, for the check of a written promise, before ParamPassInference.
    /// -fstrict-cxx-moves (on; -fno-strict-cxx-moves turns it off): a C++
    /// call whose body MoveCheck cannot inspect takes its MOVE argument at
    /// its worst (moved-from), instead of borrowing it on an unchecked
    /// assumption. The toolchain's own library borrows either way.
    pub var strict_cxx_moves: bool = true
    /// -funion-locals=all: every block-scope local with a non-trivial
    /// destructor gets union storage, not only those a site ends early
    /// (Optimize/LocalDisposition.k).
    pub var union_locals_all: bool = false
    pub var print_stats:      bool = false ///< --print-stats: Sema also reports its per-stage arena growth.
    pub var log_import_uses:  bool = false ///< --dump-import-uses: I gives each overlay an ImportUseLog.
    pub var log_deps:         bool = false ///< --dump-deps / --dump-interface: the TU gets a DepLog.
    /// -fduck-generics: `<T: type>` is the C++-checked regime rather than an
    /// error (FlagGates): its body is typed as written and clang checks each
    /// instance. OFF by default: internal, build.py turns it on for the
    /// compiler's own source. A hand-built SemaOptions agrees with the driver.
    pub var duck_generics:       bool = false
    pub var no_fp:               bool = false ///< --no-fp.
    pub var no_ffi:              bool = false ///< --no-ffi.
    pub var no_cxx:              bool = false ///< --no-cxx.
    pub var no_yield:            bool = false ///< --no-yield.
    pub var no_modules:          bool = false ///< --no-modules.
    pub var max_struct_fields:   i32  = 0     ///< 0 = unlimited.
    pub var max_function_params: i32  = 0     ///< 0 = unlimited.
    pub var max_enum_variants:   i32  = 0     ///< 0 = unlimited.
    pub var max_match_arms:      i32  = 0     ///< 0 = unlimited.
    pub var max_union_width:     i32  = 0     ///< 0 = unlimited.
    pub var max_interface_impls: i32  = 0     ///< 0 = unlimited.
    pub var max_extend_chain:    i32  = 0     ///< 0 = unlimited.
    /// --cmax-generic-depth: the longest instantiation chain the discovery
    /// fixpoint follows before it reports one (Compiler/Spec/Generics.md#m1-enumeration).
    pub var max_generic_depth: i32 = 128
    /// --cmax-generic-backtrace: instantiation-chain notes shown per error
    /// (Compiler/Spec/Generics.md#instance-diagnostics: 5, the first 3 and the last 2); 0 shows them all.
    pub var max_generic_backtrace: i32 = 5
    /// Compiler test hooks for the Panic lang item (Compiler/Spec/Panic.md#type-ids): source
    /// may name `Panic<...>`, and type ids keep only this many low bits.
    pub var test_panic_type:    bool = false
    pub var test_panic_id_bits: i32  = 32
    /// Compiler test hook (Compiler/Spec/Eval.md#deferred-conditions): EvalIfLateFolding reads every
    /// triviality fact inverted, as a LifecycleFacts bug would, so a test can
    /// show the codegen pin failing the build. No other pass sees it.
    pub var test_fold_lie: bool = false
    /// -fdestructive-moves (on; -fno-destructive-moves turns it off): a
    /// real transfer out of a local of a destructive type skips the
    /// moved-from object's destructor (Optimize/LocalDisposition.k).
    pub var destructive_moves: bool = true
    /// The build produces a library (--shared): the `pub` inferred-panic-set
    /// lint is on (Compiler/Spec/Panic.md#declared-sets). Off for an executable.
    pub var library_build: bool = false
    /// The handlers the program defines (PreprocessorOptions::handlers_set),
    /// and whether the driver read the program's files for them
    /// (handlers_scanned).
    pub var handlers_set:     u8   = 0
    pub var handlers_scanned: bool = false
    /// The target has no operating system: a failing program is ended by
    /// the handlers it defines, or by `runtime_ends` below.
    pub var no_os: bool = false
    /// The link takes a runtime that defines the crash entries
    /// (LangOptions::runtime_linked): on a target with no operating
    /// system, the default a program that defines no handler gets.
    pub var runtime_ends: bool = true
    /// The image enters at an --entry of the program's own, past the os
    /// layer's start code (LangOptions::own_entry): no fault vector is
    /// installed, so a `@signal_handler` never runs. `entry` is the --entry,
    /// which HandlerCheck reads in place of main.
    pub var own_entry: bool   = false
    pub var entry:     string = ""
    /// Files that are not parsed yet may belong to the program
    /// (LangOptions::several_actions).
    pub var several_actions: bool = false
    /// The target is UEFI: its raw entry efi_main is a program's entry
    /// like main.
    pub var uefi: bool = false
    /// This run builds a program, or checks one, not an object for a later
    /// link (-c): what the whole program needs is judged here.
    pub var whole_program: bool = true

    fn SemaOptions(self) { }

    /// Populate from the invocation. The single flag -> option boundary.
    fn load(self, ci: *CompilerInvocation?) {
        if ci == &null {
            return
        }

        self.implicit_conv        = ci->lang.implicit_conv
        self.cxx_implicit_conv    = ci->lang.cxx_implicit_conv
        self.max_type_alias_depth = ci->lang.max_type_alias_depth
        self.max_const_eval_steps = ci->lang.max_const_eval_steps
        self.max_const_eval_depth = ci->lang.max_const_eval_depth
        self.unmatched            = ci->codegen.unmatched_policy()
        self.adt_unmatched        = ci->codegen.adt_tag_policy()

        // Language gates and declaration limits. -fno-unsafe is the same
        // switch as --no-unsafe spelled as a feature, so both fold in here
        // rather than making the pass know two spellings.
        self.no_unsafe        = ci->lang.no_unsafe || ci->lang.unsafe_feature == 0
        self.unwind_all       = ci->lang.unwind == 1
        self.infer_purity     = ci->lang.infer_purity != 0
        self.strict_cxx_moves = ci->lang.strict_cxx_moves != 0
        self.union_locals_all = ci->lang.union_locals_all
        self.print_stats      = ci->frontend.print_stats
        self.log_import_uses  = !ci->frontend.dump_import_uses.is_empty()
        self.log_deps = (!ci->frontend.dump_deps.is_empty())
            || (!ci->frontend.dump_interface.is_empty())
            || ci->frontend.incremental_sema
        self.duck_generics = ci->lang.duck_generics == 1 // unset = off (see above)
        // FlagTranslator's test of a hosted target, on the resolved triple.
        var hosted = !(ci->lang.freestanding || ci->codegen.kernel_mode)
        if ci->target.no_os() {
            hosted = false
        }

        self.cxx_exceptions        = ci->lang.cxx_exceptions(hosted)
        self.handlers_set          = ci->pp.handlers_set
        self.handlers_scanned      = ci->pp.handlers_scanned
        self.no_os                 = !hosted
        self.runtime_ends          = ci->lang.runtime_linked && !ci->lang.crash_silent
        self.own_entry             = ci->lang.own_entry
        self.several_actions       = ci->lang.several_actions
        self.entry                 = ci->linker.entry.copy()
        self.uefi                  = ci->target.is_uefi()
        self.whole_program         = !ci->linker.compile_only
        self.no_fp                 = ci->lang.no_fp
        self.no_ffi                = ci->lang.no_ffi
        self.no_cxx                = ci->lang.no_cxx
        self.no_yield              = ci->lang.no_yield
        self.no_modules            = ci->lang.no_modules
        self.max_struct_fields     = ci->lang.max_struct_fields
        self.max_function_params   = ci->lang.max_function_params
        self.max_enum_variants     = ci->lang.max_enum_variants
        self.max_match_arms        = ci->lang.max_match_arms
        self.max_union_width       = ci->lang.max_union_width
        self.max_interface_impls   = ci->lang.max_interface_impls
        self.max_extend_chain      = ci->lang.max_extend_chain
        self.max_generic_depth     = ci->lang.max_generic_depth
        self.max_generic_backtrace = ci->lang.max_generic_backtrace
        self.test_panic_type       = ci->lang.test_panic_type
        self.test_panic_id_bits    = ci->lang.test_panic_id_bits
        self.test_fold_lie         = ci->lang.test_fold_lie
        self.destructive_moves     = ci->lang.destructive_moves != 0
        self.library_build         = ci->linker.shared
    }

    /// Resolve a tri-state against its profile default.
    fn on(self, v: i32, def: bool) -> bool {
        if v == -1 {
            return def
        }

        return v != 0
    }
}

/// A once-per-build selection report (SC157E / SC158E) that a parallel
/// Sema front met and did not claim: which front gets to a build-wide
/// entry first is a race, so the claim waits for the driver, which takes
/// the group's mentions in the order the front met them, at the group's
/// turn in the one-thread order (FrontendAction::_settle_once).
/// A fact a check took without proving it (Ownership.md, "Unchecked
/// assumptions"): MoveCheck borrowing a MOVE argument across a C++ call
/// whose body it could not inspect. `at` is the call.
pub class UncheckedAssumption {
    pub var at:   SourceRange = SourceRange::invalid()
    pub var text: string      = ""
    fn UncheckedAssumption(self) { }
}

/// A name SC388W reports, found by CxxNameCheck (Verify) and held until
/// NamingFixIts, after ExprTyper, has bound the names that refer to it: the
/// warning then carries the rename of the declaration and of every use.
/// For a parameter, `fn_of` and `param_index` reach the same parameter of
/// the function's other declarations (an out-of-line definition's).
pub class NamingPending {
    pub var decl:        *Decl?         = null
    pub var at:          SourceRange    = SourceRange::invalid()
    pub var orig:        string         = "" ///< the name as written.
    pub var good:        string         = "" ///< the conforming spelling; "" for none.
    pub var msg:         string         = ""
    pub var fn_of:       *FunctionDecl? = null
    pub var param_index: u32            = 0
    fn NamingPending(self) { }
}

/// A type node T left for the late fold (Type::TypeFlags::WaitsForFold),
/// with what T's walk knew where it met it: the scope names are looked up
/// in, and whether the node is a generic argument or a part of one (`W` of
/// `Buf<W>`, which reads as a value only there).
pub struct FoldWaitingType {
    pub var t:       *Type?        = null
    pub var dc:      *DeclContext? = null
    pub var arg_top: bool          = false
}

/// A primitive limit that has no literal here (`bool::MAX`, `f80::MAX` off
/// x87), filed instead of reported in a file with an `eval if`: an untaken
/// branch may name what this target lacks, so EvalIfFolding reports it once
/// it knows the branch is kept.
pub struct LimitRefusal {
    pub var range: SourceRange = SourceRange::invalid()
    pub var b:     BuiltinKind = BuiltinKind::COUNT
    pub var k:     PrimLimit   = PrimLimit::None
}

pub struct OnceMention {
    pub var sc:    *SemaContext?   = null ///< the TU whose T met it; the report goes in its sink.
    pub var entry: *InstanceEntry? = null
    pub var at:    SourceRange     = SourceRange::invalid()
}

/// The calls a vector, set or map literal of the two-word library is built
/// through: `reserve(n)` once (null when the record has none), then the add
/// per element (`push(e)`, `insert(e)`, `insert(k, v)`). Bound at typing by
/// overload resolution, so a member of a generic `extend` block carries the
/// instance ExtensionLowering's form of the call needs.
pub struct LiteralCalls {
    var reserve:      *Decl?          = null
    var reserve_inst: *InstanceEntry? = null
    var add:          *Decl?          = null
    var add_inst:     *InstanceEntry? = null
}

/// What OpenConformances held when a question, or a part of a clause, began
pub struct OpenMark {
    pub var rests: usize = 0
    pub var held:  usize = 0
    pub var links: usize = 0
    pub var tests: usize = 0
}

/// The conformances being decided in one TU (ConformanceChecking::conforms).
/// An associated type can lead a question back to itself (`Item =
/// Kids<Tree>`, whose extension asks whether Tree has that Item). It counts
/// as met there: a conformance holds when assuming it leads to no
/// contradiction. A row found under that assumption is held back until the
/// question it rests on closes: with yes it is a fact and joins the table,
/// with no it is dropped, and asked again when it is needed. A row that is
/// not ok is a fact at once, since more was assumed than may be true
pub class OpenConformances {
    /// Innermost last: conformer, interface, conformer, interface
    pub var asked: [*Type]
    /// The outermost open question the answers since the last mark rest on,
    /// 0 for the first one asked; usize::MAX for none
    pub var rests: usize = usize::MAX
    /// The rows held back, and the outermost question each rests on
    pub var held:    [*ConformanceRow]
    pub var held_on: [usize]
    /// A question that was asked inside itself has no row to name yet: the
    /// row that asked (null while it is being made) and the question
    pub var link_from: [*ConformanceRow?]
    pub var link_to:   [usize]
    /// The tests that hold only where an open question ends with no, and the
    /// outermost question each rests on
    pub var tests:    [*Expr]
    pub var tests_on: [usize]
    /// The rows that are not ok, kept while any question is open
    pub var unmet: [*ConformanceRow]
    /// Rows of the table whose bodies' rows wait until no question is open
    /// (ConformanceChecking::_witness_body_rows)
    pub var bodies: [*ConformanceRow]
    /// The tests reported, each once
    pub var told: [*Expr]
    /// The question answered with `given_is` inside itself, null for met, and
    /// nothing found meanwhile is kept (ConformanceChecking::_row_given);
    /// usize::MAX for none
    pub var given:    usize            = usize::MAX
    pub var given_is: *ConformanceRow? = null
    /// Too many questions are open inside each other: every further one counts
    /// as met until none is open. `endless_told`: the file has the error
    pub var endless:      bool = false
    pub var endless_told: bool = false
    pub fn OpenConformances(self) { }

    /// Begin a part whose answers are kept or forgotten together
    pub fn mark(self) -> OpenMark {
        var m = OpenMark{}
        m.rests    = self.rests
        m.held     = self.held.size()
        m.links    = self.link_to.size()
        m.tests    = self.tests.size()
        self.rests = usize::MAX
        return m
    }

    /// The part since `m` counts
    pub fn keep(self, const m: OpenMark) {
        self.rest_on(m.rests)
    }

    /// The part since `m` does not count: nothing found in it is kept
    pub fn forget(self, const m: OpenMark) {
        self.held.truncate(m.held)
        self.held_on.truncate(m.held)
        self.link_from.truncate(m.links)
        self.link_to.truncate(m.links)
        self.tests.truncate(m.tests)
        self.tests_on.truncate(m.tests)
        self.rests = m.rests
    }

    pub fn rest_on(self, question: usize) {
        if question < self.rests {
            self.rests = question
        }
    }

    /// Hold `row` back with what the current part rests on; nothing for null
    pub fn hold(self, row: *ConformanceRow?) {
        if row != &null {
            self.held.push(unwrap!(row))
            self.held_on.push(self.rests)
        }
    }

    /// `cond` holds only where the question the current part rests on ends
    /// with no
    pub fn deny(self, cond: *Expr) {
        self.tests.push(cond)
        self.tests_on.push(self.rests)
    }

    /// What is known of (`x`, `iface`) while a question is open: true with
    /// its row in `out`, null where it is open itself
    pub fn answer(self, x: *Type, iface: *Type, out: *(*ConformanceRow?)) -> bool {
        for var i: usize = 0; i < self.asked.size(); i += 2 {
            if self.asked[i] == x && self.asked[i + 1] == iface {
                self.rest_on(i / 2)
                self.link_from.push(&null)
                self.link_to.push(i / 2)
                *out = if (i / 2 == self.given) => (self.given_is) else => &null
                return true
            }
        }

        for var i: usize = 0; i < self.held.size(); ++i {
            if self.held[i]->conformer == x && self.held[i]->iface == iface {
                self.rest_on(self.held_on[i])
                *out = self.held[i]
                return true
            }
        }

        for var i: usize = 0; i < self.unmet.size(); ++i {
            if self.unmet[i]->conformer == x && self.unmet[i]->iface == iface {
                *out = self.unmet[i]
                return true
            }
        }

        return false
    }

    /// Question `q`, asked at `m`, closed with yes and rests on an outer one
    /// (`rests`): what rested on `q` rests on that
    pub fn hand_on(self, q: usize, const m: OpenMark) {
        for var i = m.held; i < self.held.size(); ++i {
            if self.held_on[i] >= q {
                self.held_on[i] = self.rests
            }
        }

        for var i = m.tests; i < self.tests.size(); ++i {
            if self.tests_on[i] >= q {
                self.tests_on[i] = self.rests
            }
        }

        self.keep(m)
    }
}

/// imports_reach's answers (`pub_only` off) for every file of one Sema run,
/// one bitset per import group. Built by the driver before the run's first
/// Sema: the edges are final by then, and a foreign TU made later has no
/// edges, so the answers are the walk's. Read-only after build, so parallel
/// fronts share it with no lock.
pub class ImportReach {
    priv var _group: llvm::DenseMap<u64, u64> ///< fid -> its group (fid widened: an edge target can be u32(-1)).
    priv var _col:   llvm::DenseMap<u64, u64> ///< edge target fid -> its bit.
    priv var _words: usize                    = 0
    priv var _bits:  [u64] ///< every target group g reaches: _bits[g * _words .. (g + 1) * _words).
    priv var _whole: [u8] ///< 0: group g reaches a TU outside the run, the walk answers.

    fn ImportReach(self) { }

    /// `fids` group by group, `starts` where each begins (ImportGroups):
    /// strongly connected components, each after every group it imports, so
    /// a group's imports outside it are done when it is reached.
    pub fn build(self, const fids: [u32], const starts: [usize], g: *GlobalDisambigTable) {
        self._group.clear()
        self._col.clear()
        self._bits.clear()
        self._whole.clear()
        var n = starts.size() - 1
        for var gi: usize = 0; gi < n; ++gi {
            for var k: usize = (starts[gi]); k < (starts[gi + 1]); ++k {
                self._group[fids[k] as u64] = (gi as u64)
            }
        }

        for var k: usize = 0; k < fids.size(); ++k {
            var *tu? = _tu_of(g, fids[k])
            if tu == &null {
                continue
            }

            for var j: usize = 0; j < unwrap!(tu)->import_edges.size(); ++j {
                var *e = unwrap!(tu)->import_edges.get(j)
                if !is_null_addr(e) && self._col.find(e->target_fid as u64) == self._col.end() {
                    var next = self._col.size() // before the insert grows it
                    self._col[e->target_fid as u64] = next
                }
            }
        }

        var w = ((self._col.size() as usize) + 63) / 64
        self._words = w
        for var i: usize = 0; i < n * w; ++i {
            self._bits.push(0)
        }

        for var gi: usize = 0; gi < n; ++gi {
            var whole: u8 = 1
            for var k: usize = (starts[gi]); k < (starts[gi + 1]); ++k {
                var *tu? = _tu_of(g, fids[k])
                if tu == &null {
                    continue
                }

                for var j: usize = 0; j < unwrap!(tu)->import_edges.size(); ++j {
                    var *e = unwrap!(tu)->import_edges.get(j)
                    if is_null_addr(e) {
                        continue
                    }

                    var c = self._col.find(e->target_fid as u64)->second as usize
                    self._bits[gi * w + c / 64] |= (1 as u64) << ((c % 64) as u64)
                    var h = self._group.find(e->target_fid as u64)
                    if h == self._group.end() {
                        // a TU outside the run with edges of its own: its
                        // closure is not here
                        var *ot? = _tu_of(g, e->target_fid)
                        if ot != &null && unwrap!(ot)->import_edges.size() > 0 {
                            whole = 0
                        }

                        continue
                    }

                    var hg = h->second as usize
                    if hg == gi {
                        continue
                    }

                    if hg > gi || self._whole[hg] == 0 {
                        whole = 0
                        continue
                    }

                    for var x: usize = 0; x < w; ++x {
                        self._bits[gi * w + x] |= self._bits[hg * w + x]
                    }
                }
            }

            self._whole.push(whole)
        }
    }

    /// 1: `from` reaches `target`; 0: it does not; 2: not known here (a file
    /// outside the run, or one whose closure leaves it), the caller walks.
    pub fn answer(self, from: u32, target: u32) -> u8 {
        var gi = self._group.find(from as u64)
        if gi == self._group.end() {
            return 2
        }

        var row = gi->second as usize
        if self._whole[row] == 0 {
            return 2
        }

        var c = self._col.find(target as u64)
        if c == self._col.end() {
            return 0
        }

        var b = c->second as usize
        return ((self._bits[row * self._words + b / 64] >> ((b % 64) as u64)) & 1) as u8
    }
}

/// The methods of the classes one TU asked about, by name: the ones a name
/// picks are read instead of every method of the class. Two names may share
/// a run, so a reader still compares names.
pub class MethodNames {
    /// class -> how many methods it had when filed.
    priv var _filed: llvm::DenseMap<u64, u64>
    /// class and name -> its first entry.
    priv var _first: llvm::DenseMap<u64, u64>
    /// Per entry: the method's index, and the entry after it.
    priv var _method: [usize]
    priv var _next:   [usize]

    fn MethodNames(self) { }

    priv static fn _key(cd: *Decl, const name: string) -> u64 {
        return llvm::xxh3_64bits(kairo::sref(name)) ^ ((cd as usize as u64) >> 4)
    }

    /// The `count` methods of `cd` are filed.
    pub fn has(self, cd: *Decl, count: usize) -> bool {
        var it = self._filed.find(cd as usize as u64)
        return it != self._filed.end() && it->second as usize == count
    }

    /// Starts filing the `count` methods of `cd`, the last one first: add()
    /// puts each ahead of the ones filed before it, those of a class filed
    /// again because it grew included.
    pub fn begin(self, cd: *Decl, count: usize) {
        self._filed[cd as usize as u64] = count as u64
    }

    pub fn add(self, cd: *Decl, const name: string, method: usize) {
        var next = self.first(cd, name)
        self._first[MethodNames::_key(cd, name)] = self._method.size() as u64
        self._method.push(method)
        self._next.push(next)
    }

    /// The entry of the first method of `cd` that may be named `name`, and
    /// the one after `entry`; usize::MAX for none.
    pub fn first(self, cd: *Decl, const name: string) -> usize {
        var it = self._first.find(MethodNames::_key(cd, name))
        return if (it != self._first.end()) => (it->second as usize) else => usize::MAX
    }

    pub fn after(self, entry: usize) -> usize {
        return self._next[entry]
    }

    pub fn method(self, entry: usize) -> usize {
        return self._method[entry]
    }
}

priv fn _tu_of(g: *GlobalDisambigTable, fid: u32) -> *TranslationUnit? {
    var *c? = g->get_context(fid)
    if c == &null {
        return &null
    }

    return c->tu
}

/// SemaContext::imports_reach by a walk of the import edges, for a caller
/// that holds no SemaContext.
pub fn imports_walk(g: *GlobalDisambigTable, from: u32, target: u32, pub_only: bool) -> bool {
    var *start? = _tu_of(g, from)
    if start == &null {
        return false
    }

    var seen                     = llvm::DenseSet<u64>()
    var work: [*TranslationUnit]
    work.push(start)
    seen.insert(from as u64)
    while !work.is_empty() {
        var *t = work[work.size() - 1]
        work.pop()
        for var i: usize = 0; i < t->import_edges.size(); ++i {
            var *ed = t->import_edges.get(i)
            if is_null_addr(ed) {
                continue
            }

            if pub_only {
                var *eid? = dyn_cast_if_present<ImportDecl>(ed->decl)
                if eid == &null || !eid->is_public() || eid->has_ffi_linkage() {
                    continue
                }
            }

            if ed->target_fid == target {
                return true
            }

            if !seen.insert(ed->target_fid as u64).second {
                continue
            }

            var *nt? = _tu_of(g, ed->target_fid)
            if nt != &null {
                work.push(nt)
            }
        }
    }

    return false
}

pub class SemaContext {
    pub var ctx:   *ASTContext          = unset_ptr<ASTContext>()
    pub var tu:    *TranslationUnit?
    pub var g:     *GlobalDisambigTable = unset_ptr<GlobalDisambigTable>() ///< cross-TU context access (fid -> ctx).
    pub var diag:  *BufferedDiagSink    = unset_ptr<BufferedDiagSink>()
    pub var opts:  SemaOptions
    pub var phase: SemaPhase            = SemaPhase::Parsed
    /// The last lowering that started (Sema/Lower/LowerStep.k): written
    /// only by begin_lower / end_lowerings, in the enum's order.
    priv var _lower: LowerStep = LowerStep::None
    pub var instances: *InstantiationRegistry = unset_ptr<InstantiationRegistry>()
    /// Non-null while this TU's front runs on a pool worker (SemaSlot::
    /// run_front): T's once-per-build selection reports are appended here,
    /// a list the group's TUs share, instead of claimed where T meets them
    /// (TypeResolution::report_selection). Null on the driver, which
    /// claims in order.
    pub var once_log: unsafe *[OnceMention] = &null
    /// Fills instances of IMPORTED class templates from clang (MemberLookup's
    /// trigger). Build-wide, owned by CompilerInstance and wired by the driver
    /// after construction; null when nothing imports C++; every reader
    /// treats null as "cannot fill", which leaves lookup on the pattern.
    pub var foreign: *ForeignInstantiate? = null
    /// Answers the conformance conjuncts a partial specialization is
    /// selected by (settle_entry). Sema's own, wired by it; null leaves
    /// such a conjunct undecided.
    pub var partial_oracle: *PartialOracle? = null
    /// Runs the constructor calls in generic value arguments
    /// (ValueSlot::built). Sema's own, wired by it; null leaves them calls.
    pub var value_oracle: *ValueOracle? = null
    /// What each constructor call gave, by node: its body is lowered later,
    /// in place. And the calls that run now, outermost first.
    pub var built_values: llvm::DenseMap<u64, unsafe *Type>
    /// Why a call that depends on nothing gave no value, at the index its node
    /// has in `unbuilt_values`.
    pub var unbuilt_values:  llvm::DenseMap<u64, u64>
    pub var unbuilt_why:     [BuiltValue]
    pub var building_values: [*Type]
    /// The records whose size is being read, outermost first
    /// (ValueOracle::laid_out): one met again needs its own size.
    pub var measuring: [*Decl]
    /// A conformance can be tested in this TU: its types are resolved and
    /// its interfaces composed (set by Sema after ConstraintExtraction).
    /// Before that the requirement lists are not final, so a conjunct a
    /// type needs answered while T runs (`X<A>::Member`) is assumed to
    /// hold and marked (PartialQuestions::early); ConformanceChecking asks
    /// again and reports a selection the real answer changes.
    pub var conformance_ready: bool = false
    /// The instances whose selection took an assumed answer in this TU,
    /// and where each was first named (invalid when no written mention is
    /// known): ConformanceChecking asks each again (run). A type's
    /// qualifier (`X<A>::Member`) is never a live instance, so the
    /// instance checks alone would miss it.
    pub var early_partials:    [*InstanceEntry]
    pub var early_partials_at: [SourceRange]
    /// The instances settle_entry is answering for, innermost last: a
    /// conformance test that reads the same instance's body again
    /// takes the selection as it stands instead of asking in a loop.
    priv var _settling: [*InstanceEntry]
    /// The names spec_named_unreached answers by, read at its first question:
    /// the specializations written `fn <> name<...>`, and the members of the
    /// extensions with no generic parameters.
    priv var _far_specs:   [string]
    priv var _far_members: [string]
    priv var _far_read:    bool     = false
    /// The clang builtins, as the fourth source of unqualified names (N(b),
    /// on a total miss only). Build-wide, owned by CompilerInstance and wired
    /// like `foreign`; null or unready means every builtin misses into R020E.
    pub var builtins: *BuiltinImport? = null

    /// The build's lang items, OWNED by GlobalDisambigTable and observed here.
    /// Per-TU storage was the bug: every TU re-bound them by unqualified name
    /// from its own root, so a file that never mentioned `Vector` had no handle
    /// and one that declared its own shadowed the real one. Filled once, by the
    /// builtin TU between its N and T.
    pub var well_known: *WellKnownDecls = unset_ptr<WellKnownDecls>()

    /// THE shared lookup core (N and T both stand on it; see NameLookup.k
    /// for the four primitives and the LookupResult lifetime law).
    pub var lookup: NameLookup

    /// THE canonical type store. Borrowed from GlobalDisambigTable, NOT owned:
    /// canonical identity is build-wide (see CanonicalTypes.k header).
    pub var types: *CanonicalTypeStore = unset_ptr<CanonicalTypeStore>()

    /// THE bound table: requires-clause conformance constraints keyed by the
    /// OWNER decl (function / type / extension), as
    /// `reinterpret_cast::<u64>(decl)`. Written once by ConstraintExtraction
    /// in the T stage; read by ChainBinding's dependent path (what a `T` in a
    /// body is allowed to see) and, later, by ConformanceChecking.
    ///
    /// Keyed by decl rather than by param because that is the granularity the
    /// clause is written at: one requires clause belongs to one declaration,
    /// and which param each conjunct names is a property of the conjunct.
    pub var bounds: llvm::DenseMap<u64, ConstraintSet>

    /// Demand-driven resolution memo + cycle stack. Per-TU, unsynchronized.
    pub var rstate: ResolutionState

    /// N's decision log, for `--print-sema`. Recording is enabled once here
    /// and nowhere else; every pass writes to it unconditionally and the
    /// trace itself no-ops when off. READ-ONLY for everyone but SemaDump: a
    /// pass that consults this is a pass whose behavior changes under the flag
    /// meant to explain it.
    pub var trace: ResolutionTrace

    /// The `@implicit op as` each implicitly converted expression calls,
    /// keyed by the Expr as `reinterpret_cast::<u64>(expr)`. Written where
    /// the conversion is accepted: ExprTyper::check_convertible, and for a
    /// member or operator found on a conversion's result (ConversionHop)
    /// MemberTyping, keyed by the chain, and OperatorTyping. The
    /// call has no node in the tree, before the lowerings or after (EmitIR
    /// spells it as a `static_cast` from the two types), so this is the
    /// only place FnPurityCheck can learn of it: without it a const / @pure
    /// function, written or inferred, calls an impure conversion unjudged.
    /// The exception is an initializer another file's check reads, which has
    /// the call written out (ImplicitConvLowering::_shared).
    pub var implicit_convs: llvm::DenseMap<u64, *FunctionDecl>

    /// Whether each conditional extension asked about so far exists in this
    /// TU (extension_gate_holds), keyed by the ExtensionDecl's address.
    /// Asked when a lookup first reaches the extension's target, and the
    /// answer is a lookup per path.
    pub var gate_answers: llvm::DenseMap<u64, bool>
    /// No file MemberLookup's extension index reads changes during the rest
    /// of this TU's Sema, so its MemberLookups share ext_index instead of each
    /// building one. True for a front group's TUs from the start
    /// (SemaSlot::run_front): they declare no extension, and a barrier
    /// group, the only kind whose extensions change, never runs beside them.
    /// For any other TU once T is done with its group (Sema::type_bodies).
    /// The Semas die with their group, before any file is checked again
    pub var ext_stable: bool           = false
    pub var ext_index:  ExtensionIndex
    /// The virtual methods of the larger base classes (overridden_at).
    pub var virtual_names: MethodNames
    /// Conditional extensions of this file whose paths the file does not
    /// declare itself (ExtensionGate::local false). Counted by
    /// DeclaredQueryFolding; ConditionalExtensionCheck walks the file only
    /// when there is one.
    pub var conditional_blocks: u32 = 0

    /// Member steps typed through a conversion of their receiver
    /// (ChainExpr::Step::hop_conv). ImplicitConvLowering walks the TU for
    /// them only when there is one.
    pub var conversion_hops: u32 = 0
    /// Fixed-array operands of an operator their slice view declares
    /// (`a == b`, `v in a`), keyed by the operand expression, with the view
    /// type (TypeUtil::array_view). ImplicitConvLowering writes the view
    /// around each; counted in conversion_hops.
    pub var array_view_operands: llvm::DenseMap<u64, *Type>
    /// The implicit_conv_targets entries that are an operator's left
    /// operand converted to the type that declares the operator. Such a
    /// conversion is written out even when it is a member's `op as`.
    pub var hop_operands: llvm::DenseSet<u64>

    /// The type each implicit_convs entry converts to, cv and reference
    /// dropped, under the same key. The expression's own type is the
    /// source, and a generic operator's written result is not the target.
    pub var implicit_conv_targets: llvm::DenseMap<u64, *Type>
    /// The registered instance of a generic extension's operator among the
    /// implicit_conv_targets entries, under the same key.
    pub var implicit_conv_instances: llvm::DenseMap<u64, *InstanceEntry>

    /// The extension's `@implicit op as` a loop binder's written type is
    /// reached through (`for p: Path in names`), keyed by the binder's
    /// VariableDecl, and that operator's instance when its extension is
    /// generic. Written by StmtTyping; IterLowering writes the call into
    /// the binder's initializer, which does not exist before it runs.
    pub var binder_convs:          llvm::DenseMap<u64, *FunctionDecl>
    pub var binder_conv_instances: llvm::DenseMap<u64, *InstanceEntry>

    /// The `==` a literal or constant pattern on a record column (struct,
    /// class, enum) tests with, keyed by the Pattern as
    /// `reinterpret_cast::<u64>(pattern)`: a BinaryOperatorExpr X typed as
    /// `<column> == <value>`, carrying resolved_op / op_rewrite /
    /// op_instance. One writer: PatternTyping. MatchLowering renders the
    /// test from it (OperatorLowering already ran, so the record's `op ==`
    /// has no other way into the lowered tree); its lhs is a stand-in and is
    /// never emitted.
    pub var pattern_eqs: llvm::DenseMap<u64, *Expr>

    pub var lifecycle: unsafe *void = &null ///< the Sema-owned ClassLifecycle; one writer: Sema. Untyped because ClassLifecycle imports this file.
    /// The build-wide panic-set table (`*EffectTable`, EffectPropagation.k),
    /// owned by the driver and solved at the Typed barrier, one import
    /// cycle (or one TU) at a time.
    /// Null when nothing set one up: PanicEffectChecking then solves this TU
    /// alone. Untyped for the same import-cycle reason as `lifecycle`.
    pub var effects: unsafe *void = &null

    /// The statements `@allocator` put at the head of a body
    /// (`*Stmt` as u64): each guard, and a transfer constructor's takeover
    /// of its source's arena (ScopedAllocatorExpand, ScopedArenaMethods).
    /// They belong to the object's life, not to the part of a constructor
    /// that runs before the object exists: CtorInitCheck does not read them
    /// as uses of `self` or let them move its frontier, and
    /// CtorInitLowering puts them at the head of S_post.
    pub var scoped_lead: llvm::DenseSet<u64>

    /// The expressions a transfer moves from (`*Expr` as u64): a MOVE value
    /// passed, initialized from or assigned. One writer, MoveCheck, which
    /// decides it alongside use-after-move; one reader, CopyMoveLowering,
    /// which casts each to `T&&`. So the move C++ performs is exactly the
    /// one the checker counted.
    pub var move_sites: llvm::DenseSet<u64>
    /// Transfers in a generic body that move only at an instance whose type
    /// cannot be copied (MoveCheck::_instance_move): CopyMoveLowering casts
    /// each so (TypeCastExpr::instance_move), and the instance check judges
    /// a read after one. Disjoint from move_sites.
    pub var instance_move_sites: llvm::DenseSet<u64>
    /// The real transfers of a whole local MoveCheck met (MoveKind::Transfer,
    /// and a `return x` of the same type, which C++ moves on its own):
    /// site -> the VariableDecl, both as u64. One writer, MoveCheck
    /// (record_real_transfer), which clears it at the start of each run;
    /// read by a provider through is_real_transfer
    /// (Optimize/LocalDisposition.k).
    pub var real_moves: llvm::DenseMap<u64, u64>
    /// Of real_moves, those a provider disarmed (disarm_local_at): the
    /// moved-from local is not destroyed. CopyMoveLowering moves each onto
    /// its cast (TypeCastExpr::disarms).
    pub var disarm_sites: llvm::DenseMap<u64, u64>
    /// Arguments that may hand their storage to the by-value parameter
    /// they are passed to (TypeCastExpr::hand): the argument -> the
    /// ParamDecl, both as u64. One writer, MoveCheck::_call, which clears
    /// it at the start of each run; CopyMoveLowering moves each onto a cast.
    pub var hand_sites: llvm::DenseMap<u64, u64>
    /// Moves into a parameter MoveCheck could not see (a callee clang
    /// resolves per instance, a `fn` value): the moved place keeps its
    /// destructor (MoveKind::UnknownParam). Written by MoveCheck, which
    /// clears it at the start of each run; CopyMoveLowering marks the
    /// move's cast with it (TypeCastExpr::kept).
    pub var kept_move_sites: llvm::DenseSet<u64>
    /// The `move(x)` calls `__builtin_construct_at<T>(ptr, move(x))` builds
    /// its object from, and those of a local passed to a C++ `T&&`
    /// parameter (`*Expr` as u64), which MoveCheck counts as one transfer:
    /// CopyMoveLowering replaces each with `x` as the xvalue its `@move`
    /// parameter binds, so no temporary sits between `x` and the
    /// constructor. Written by MoveCheck, which clears it at the start of
    /// each run.
    pub var forward_sites: llvm::DenseSet<u64>
    /// The `move(x)` of a local that is the one argument of a member call
    /// whose C++ overload the instance picks (`v.push_back(move(x))`, `v` a
    /// container of `T`) -> that call, both as u64. CopyMoveLowering makes
    /// each the cast the instance decides (TypeCastExpr::taker). Written by
    /// MoveCheck, which clears it at the start of each run.
    pub var forward_takers: llvm::DenseMap<u64, u64>
    /// The `x ?? y` (`*Expr` as u64) whose result is only read in place and
    /// so borrows its operands: neither moves, and the value is whichever
    /// operand is chosen, where it is. One writer, MoveCheck
    /// (_coalesce_borrows), which clears it at the start of each run; one
    /// reader, CoalesceLowering.
    pub var coalesce_borrows: llvm::DenseSet<u64>
    /// The locals (`*VariableDecl` as u64) declared without an initializer
    /// whose defaults keep a view of a temporary, an error once one is read
    /// before a whole assignment. Written by GeneratorEscapeCheck, which
    /// clears it at the start of each run; MoveCheck, which knows the reads,
    /// takes each one out that it reports (_read_default).
    pub var dead_defaults: llvm::DenseSet<u64>
    /// Reads of what braces in a generic body leave unset only where a
    /// specialization serves the instance. One writer, MoveCheck
    /// (_keep_spec_read), which clears it at the start of each run; one
    /// reader, ArrayIndexCheck, which files each with its braces.
    pub var spec_unset_reads: [SpecUnsetRead]
    /// The vector, set and map literals (`*Expr` as u64) whose elements
    /// cannot be copied, so each is moved in through
    /// TypeUtil::literal_build. One writer, MoveCheck, which records the
    /// move of each element alongside; one reader, ListLiteralLowering.
    pub var built_literals: llvm::DenseSet<u64>
    /// Of built_literals, those that fill the local they initialize
    /// (TypeUtil::literal_fills). Every other one is built in a local of
    /// its own and moved out of the expression, and MoveCheck has checked
    /// that its container can be.
    pub var filled_literals: llvm::DenseSet<u64>
    /// Per non-empty vector, set or map literal (`*Expr` as u64) of the
    /// two-word library: the members it is built through. One writer,
    /// LiteralTyping; read by MoveCheck (the literal can be built) and
    /// ListLiteralLowering (the calls).
    pub var literal_calls: llvm::DenseMap<u64, LiteralCalls>
    /// AssocTypes whose bounds this TU is computing right now
    /// (Substitution::bound_ifaces): the cycle guard, kept per TU because
    /// the canonical node it guards is shared with TUs typed on other
    /// threads.
    pub var assoc_busy: llvm::DenseSet<u64>

    /// The type equalities the declaration being typed may rely on, as
    /// pairs (kept, replaced): each `requires __builtin_is_same<A, B>()`
    /// conjunct of the function, of its record and of the record its
    /// extension extends. Conversion reads both sides of a conversion with
    /// `replaced` rewritten to `kept`, so the two are one type in the body.
    /// One writer: the typer, around a function's body (TyperFrame).
    pub var same_types: [*Type]

    /// The type packs whose `for x in xs` bodies are open around the walk,
    /// innermost last: in there the pack's name is the type of the argument
    /// the body is on. Pushed and popped by each pass that reads the types
    /// of a body (TypeResolution, StmtTyping).
    pub var pack_loops: [*Type]

    /// The `impl` conjuncts the body being walked may rely on that the
    /// bound table does not hold for it (TypeUtil::body_clauses): a
    /// member's `P impl I` on its record's parameter, a conjunct on an
    /// associated type (`J::Item impl Eq`), and the same from enclosing
    /// functions and the extension or record around the body. The taken
    /// branch of an `eval if` adds the conjuncts of its condition. Every
    /// bound reader appends what these grant (TypeUtil::append_clause_ifaces).
    /// Set and put back by each pass that walks a body
    /// (TypeUtil::enter_body, enter_branch).
    pub var clause_bounds: [*ConstraintExpr]

    /// The conformances being decided in this TU
    pub var open_rows: OpenConformances
    /// Conformer, interface, conformer, interface: the pairs that do not
    /// conform though a generic declaration's witness stands for them in C++
    /// (ConformanceRow::refused). ConformanceChecking::_carry_refused gives
    /// each conformer's instance its row
    pub var turned_away: [*Type]

    /// Every `where` dispatch group of this TU that WhereGuardCheck passed,
    /// flat: one group is a run of members sharing `where_lead`, in
    /// DISPATCH order: the guarded ones as declared, then the unguarded
    /// fallback, wherever it was declared. A run with no fallback ends in a guarded
    /// member whose guard the earlier ones were proven to leave nothing
    /// for, which is called without being tested. One writer,
    /// WhereGuardCheck; one reader, WhereDispatchLowering.
    pub var where_groups: [*FunctionDecl]

    /// The statements each function-body `eval if` EvalIfFolding folded
    /// spliced into its block, one list per fold. A path one of them ends
    /// ends only on this target and configuration, so ControlFlowAnalysis
    /// does not call the code after it dead. Held by node: every token of a
    /// macro expansion has the invocation's range.
    pub var folded_eval_ifs: [[*Stmt]]

    /// Indices into TranslationUnit::deferred_macro_errors of the compile_*
    /// diagnostics in an `eval if` E left to the late fold: reported by the
    /// late fold if it keeps their branch. One writer: EvalIfFolding.
    pub var held_macro_diags: [usize]

    /// The same for an unknown C macro use (an index into
    /// TranslationUnit::foreign_macro_uses) in a generic body, which E took
    /// out of its branch, so no literal of it is left to report it.
    pub var held_foreign_uses: [usize]

    /// The limits PrimitiveLimitDesugar refused in a file with an `eval if`,
    /// not yet reported. One writer: PrimitiveLimitDesugar; one reader:
    /// EvalIfFolding, which drops those in a branch it discards and holds
    /// those in an `eval if` left to the late fold.
    pub var limit_refusals: [LimitRefusal]

    /// How many function-body `eval if`s E left to the late fold because
    /// their condition reads a type fact (ConditionalStmt::eval_deferred in
    /// a body). EvalIfLateFolding walks function bodies only when one is
    /// here. One writer: EvalIfFolding.
    pub var deferred_body_ifs: u32 = 0

    /// Every declaration-scope `eval if` E deferred on a type fact, with the
    /// declarations of each of its branches (Compiler/Spec/Eval.md#deferred-conditions). One writer,
    /// EvalIfFolding (filed in E, retired by the late fold); readers N(a)
    /// and RedeclMerge (sibling branches never conflict) and the late fold.
    pub var eval_branches: EvalBranchTable

    /// The files whose `extend` blocks this TU sees (Compiler/Spec/MemberLookup.md, the
    /// extension-visibility rule): its own, each file it imports, and what
    /// those re-export (`pub` edges onward, and `prot` ones within the
    /// module, transitively).
    /// One set per TU, built on first need by
    /// sees_extension_file; member lookup, operator lookup and conformance
    /// all ask it, so the three cannot disagree. Membership only.
    pub var ext_visible:       llvm::DenseSet<u64>
    pub var ext_visible_built: bool                = false
    /// The run's import closures, set by the driver (null: imports_reach walks).
    pub var reach: *ImportReach? = null

    /// Every `typeof e` written in a type position, in the order T met
    /// them. T cannot resolve one (no expression has a type yet); a
    /// variable's whole declared type is resolved by StmtTyping::
    /// resolve_typeof_type, and one left without a canonical after typing
    /// is reported by ExprTyper instead of reaching codegen.
    pub var typeof_types: [*Type]

    /// Every type node T left for the late fold, children before parents,
    /// in the order T met them. EvalIfFolding::run_late resolves them again
    /// after each round that decided something; one whose names still
    /// wait is filed again.
    pub var fold_waiting: [FoldWaitingType]

    /// Each `<T: type>` parameter a member step went through, with the first
    /// such step's range, in the order ChainBinding met them. One writer,
    /// ChainBinding (the `: type` branch of a dependent step); one reader,
    /// FlagGates, whose error for `: type` without -fduck-generics offers to
    /// delete the bound only when nothing here says the body needs it.
    pub var duck_member_params: [*GenericParamDecl]
    pub var duck_member_at:     [SourceRange]

    /// This TU is the file a program starts from: a command-line input,
    /// not one reached through an import or a C++ `#include`. Nothing in the
    /// TU says it, so the DRIVER sets it before the run (Compiler/Spec/ScriptMode.md#which-file-is-a-script); a
    /// root with top-level statements and no `fn main` is a script
    /// (ScriptRules::is_script). Every other TU's top-level statement is an
    /// error, since nothing would run it.
    pub var script_root: bool = false

    /// A lowering minted a jump to a label ahead of it: a delivery to a
    /// `try` (PanicLowering), a labelled `break` or `continue`
    /// (LabelLowering). JumpPadLowering reads the bodies only then.
    pub var jumps_ahead: bool = false

    /// The first top-level statement of the script ScriptLowering turned
    /// into `main`; invalid when this TU is no script, or lowering never
    /// ran. One writer, ScriptLowering; one reader, the driver, which
    /// rejects two scripts linked into one program by these ranges.
    pub var script_at: SourceRange = SourceRange::invalid()

    /// The name of the `fn main` a root input (script_root) writes; invalid
    /// for any other TU, a script, or a file without one. One writer,
    /// ScriptLowering; one reader, the driver, which rejects two entries in
    /// one program by these ranges and script_at.
    pub var main_at: SourceRange = SourceRange::invalid()

    /// diag->error_count() at construction; errored() reports only errors
    /// sema itself produced (parse errors already gated the run).
    pub var error_count_base: u32 = 0

    /// Errors among error_delta() whose damage is already fenced off: the
    /// node or name they concern is poisoned at every use, so resolving the
    /// rest of the TU yields information rather than cascade. The stage
    /// gates (Sema::_hard_stop) do not count them; errored() still does, so
    /// the TU still fails. Writers: I's eager R016E, the use-site R016E
    /// (MemberLookup::report_lazy_ambiguity), N's R020E for an undeclared
    /// expression head, ChainBinding's member misses (R025E), and two of
    /// RedeclMerge's: R029E on a repeated generic definition, and SC116E on
    /// a C++ function Kairo cannot define, whose definition is sound Kairo
    /// that only code generation cannot write.
    pub var contained_errors: u32 = 0

    /// This TU's unchecked assumptions, in the order the checks made them,
    /// each once; --print-unchecked-assumptions prints them.
    pub var unchecked: [UncheckedAssumption]

    /// SC388W findings waiting for their fix-its (NamingPending).
    pub var naming_pending: [NamingPending]

    /// Adds `text` at `at` to `unchecked` unless it is there already.
    fn assume(self, at: SourceRange, const text: string) {
        for var i: usize = 0; i < self.unchecked.size(); ++i {
            if self.unchecked[i].at == at && self.unchecked[i].text == text {
                return
            }
        }

        var u = UncheckedAssumption()
        u.at   = at
        u.text = text.copy()
        self.unchecked.push(u)
    }

    /// Default ctor: leaves the context UNWIRED (null handles, Parsed phase).
    /// Exists so a by-value SemaContext member (e.g. Sema::sc) can be
    /// default-constructed and then assigned the wired form below. A pass must
    /// never run against a default-constructed context the driver always
    /// assigns SemaContext(ctx, g) before scheduling any stage.
    fn SemaContext(self) {
        self.tu               = &null
        self.phase            = SemaPhase::Parsed
        self.error_count_base = 0
    }

    pub fn SemaContext(self, ctx: *ASTContext, g: *GlobalDisambigTable?) {
        self.ctx = ctx
        self.g     = unwrap!(g)
        self.tu    = ctx->tu
        self.diag  = &ctx->diag_sink
        self.phase = SemaPhase::Parsed
        self.opts.load(ctx->ci)
        self.lookup.init(self.tu)
        // Before any pass: I is the first reader of other files.
        if self.opts.log_deps && self.tu != &null && self.tu->dep_log == &null {
            self.tu->dep_log        = ctx->alloc_init_pp_cleanup<DepLog>()
            self.tu->dep_log->owner = (self.tu as usize as u64)
        }

        // The store is build-wide and idempotently initialized, so every TU
        // may ask; the first caller wins and the rest are a locked bool read.
        // Pointer width comes from the target, which is the only thing about a
        // builtin that is not fixed by its own name.
        if g != &null {
            self.instances  = g->instances()
            self.types      = g->types()
            self.well_known = g->well_known()
            var pbits:   usize   = 64
            var i64_long         = true
            var ldb:     usize   = 0
            var lda:     usize   = 0
            var wcb:     usize   = 0
            var aligns:  [usize]
            if !is_null_addr(ctx->ci) {
                pbits    = ctx->ci->target.pointer_width
                i64_long = ctx->ci->target.int64_is_long
                ldb      = ctx->ci->target.long_double_bits
                lda      = ctx->ci->target.long_double_align
                wcb      = ctx->ci->target.wchar_bits
                aligns   = ctx->ci->target.builtin_align.copy()
            }

            if pbits == 0 {
                pbits    = 64
                i64_long = true
            }

            self.types->init(pbits, i64_long, ldb, lda, wcb, aligns)
        }

        if !is_null_addr(ctx->ci) {
            // A library TU's frames are all the library's.
            var lib_cap = ctx->ci->frontend.library_scope_depth() as usize
            self.rstate.set_max_depth(
                if (self.in_library()) => (lib_cap)
                else => (ctx->ci->frontend.max_scope_depth as usize),
                lib_cap,
            )
        }

        // Tracing costs one branch per name when off, so it is gated on the
        // only flag that reads it rather than on a build mode.
        // Both dumps read the trace, and --print-lowered runs strictly after
        // --print-sema's cut, so recording has to survive the lowerings.
        if !is_null_addr(ctx->ci) {
            self.trace.enabled = ctx->ci->frontend.print_sema || ctx->ci->frontend.print_lowered
        }

        self.error_count_base = self.diag->error_count()
    }

    /// ## Phase discipline

    /// Passes call this first thing in run(). Firing it means the driver
    /// schedule and the pass's precondition disagree: a bug in Sema.k,
    /// never in the pass.
    /// An `extend` block in file `fid` is visible to this TU: the TU's own
    /// file, a builtin file (seen by every TU, like its names), a file this
    /// TU imports, or one an imported file re-exports. Without the filter a TU saw every extension
    /// whose file happened to be resolved before it looked, so one program
    /// type-checked or not by check order. Rule (c), an extension
    /// beside its target type, is the caller's: only it knows the target.
    pub fn sees_extension_file(self, fid: u32) -> bool {
        if !is_null_addr(self.ctx) && fid == self.ctx->fid {
            return true
        }

        if !is_null_addr(self.g) && self.g->is_builtin_fid(fid) {
            return true
        }

        if !self.ext_visible_built {
            self._build_ext_visible()
        }

        return self.ext_visible.contains(fid as u64)
    }

    priv fn _build_ext_visible(self) {
        self.ext_visible_built = true
        var *root? = self.tu
        if root == &null || is_null_addr(self.ctx) {
            return
        }

        self.ext_visible.insert(self.ctx->fid as u64)
        var work: [*TranslationUnit]
        work.push(root)
        while work.size() > 0 {
            var *t = work[work.size() - 1]
            work.pop()
            for var i: usize = 0; i < t->import_edges.size(); ++i {
                var *ed = t->import_edges.get(i)
                if is_null_addr(ed) {
                    continue
                }

                var f = ed->target_fid
                // ffi or unresolved: no Kairo extension behind it. A native
                // edge to fid 0 is the first input, imported back by a module.
                var *eid?   = dyn_cast_if_present<ImportDecl>(ed->decl)
                var native0 = f == 0 && eid != &null && eid->file_seg_count > 0
                if f == 0 && !native0 || f == u32::MAX {
                    continue
                }

                // Past this TU's own imports only a re-export carries an
                // extension onward: a `pub import` (a module.k's
                // exports are its `pub import`s), or a `prot import` when
                // this TU is in the module of the file that wrote it, the
                // only files a `prot` re-export is for (imports.mdx). A
                // file's `priv import` is its own business, so what it
                // brings in is not its importers'. Conformance asks this
                // set too, so an impl that arrives only through a private
                // edge further down cannot satisfy a bound here either.
                if t != root {
                    if eid == &null {
                        continue
                    }

                    if !reexports_to(eid, t, root) {
                        continue
                    }
                }

                if !self.ext_visible.insert(f as u64).second {
                    continue
                }

                if is_null_addr(self.g) {
                    continue
                }

                var *c? = self.g->get_context(f)
                if c == &null {
                    continue
                }

                var *ot? = c->tu
                if ot != &null {
                    work.push(ot)
                }
            }
        }
    }

    /// The TU of file `fid`; null without a global table, or for a file
    /// that is no TU (a header).
    pub fn tu_of_fid(self, fid: u32) -> *TranslationUnit? {
        if is_null_addr(self.g) {
            return &null
        }

        return _tu_of(self.g, fid)
    }

    /// File `from` imports `target`, transitively. `pub_only`: through
    /// `pub import`s of Kairo modules alone, the only edges that carry a
    /// file to an importer outside its module (a re-export chain).
    pub fn imports_reach(self, from: u32, target: u32, pub_only: bool) -> bool {
        if from == u32::MAX {
            return false
        }

        if !pub_only && self.reach != &null {
            var a = unwrap!(self.reach)->answer(from, target)
            if a != 2 {
                return a == 1
            }
        }

        return !is_null_addr(self.g) && imports_walk(self.g, from, target, pub_only)
    }

    /// Holds what is reported from here to drop_held, which takes the sink
    /// returned: a trial, whose errors only say that it failed.
    pub fn hold_diags(self) -> *BufferedDiagSink {
        var *real = self.diag
        self.diag = @create BufferedDiagSink()
        return real
    }

    /// Ends hold_diags: `real` is the sink again and nothing held is reported.
    /// True when none of it was an error.
    pub fn drop_held(self, real: *BufferedDiagSink) -> bool {
        var *held = self.diag
        var ok    = held->error_count() == 0
        held->discard()
        self.diag = real
        @destroy held
        return ok
    }

    pub fn require_phase(self, min: SemaPhase) {
        eval if !defined!(NDEBUG) {
            if !((self.phase as u8) >= (min as u8)) {
                kairo::std::ice_fail(
                    r"SemaContext: pass ran before its precondition phase (driver schedule bug)",
                )
            }
        }
    }

    /// A lowering's first act (its `run()`): `step` must be the one right
    /// after the last that started, so the order in LowerStep is the order
    /// the passes run in, and each header's "after" / "before" holds.
    pub fn begin_lower(self, step: LowerStep) {
        eval if !defined!(NDEBUG) {
            if (step as u8) != (self._lower as u8) + 1 {
                kairo::std::ice_fail(
                    r"SemaContext: lowering ran out of its LowerStep order (Sema::_stage_lowerings schedule bug)",
                )
            }
        }

        self._lower = step
    }

    /// Gives `to`, the node a lowering built in place of `from`, the transfer
    /// records MoveCheck made for `from`. CopyMoveLowering reads them by node,
    /// so a pass that runs before it and replaces a marked node with another
    /// carries them over, or the move is a copy the backend refuses.
    pub fn carry_move_sites(self, from: *Expr, to: *Expr) {
        var a = from as usize as u64
        var b = to as usize as u64
        if self.move_sites.count(a) != 0 {
            self.move_sites.insert(b)
        }

        if self.instance_move_sites.count(a) != 0 {
            self.instance_move_sites.insert(b)
        }

        if self.kept_move_sites.count(a) != 0 {
            self.kept_move_sites.insert(b)
        }

        if self.forward_sites.count(a) != 0 {
            self.forward_sites.insert(b)
        }

        var hand = self.hand_sites.find(a)
        if hand != self.hand_sites.end() {
            var to_param = hand->second
            self.hand_sites[b] = to_param
        }

        var taker = self.forward_takers.find(a)
        if taker != self.forward_takers.end() {
            var call = taker->second
            self.forward_takers[b] = call
        }
    }

    /// Sema::_stage_lowerings, after its last pass: every step ran.
    fn end_lowerings(self) {
        self.begin_lower(LowerStep::Done)
    }

    /// SequenceCheck is done: from here on Kairo's evaluation order is
    /// written into the tree, and a pass that mints a call with two
    /// effectful operands ICEs at the mint (LowerSynth::_mint_check) unless
    /// it says the order is unobservable.
    fn sequenced(self) -> bool {
        return (self._lower as u8) > (LowerStep::SequenceCheck as u8)
    }

    /// Driver-only. Monotonic.
    fn advance_phase(self, p: SemaPhase) {
        eval if !defined!(NDEBUG) {
            if !((p as u8) > (self.phase as u8)) {
                kairo::std::ice_fail(
                    r"SemaContext: phase must advance monotonically",
                )
            }
        }

        self.phase = p
    }

    /// `t` is a type pack one of the open loops runs over (pack_loops).
    pub fn in_pack_loop(self, t: *Type?) -> bool {
        for var i: usize = 0; i < self.pack_loops.size(); ++i {
            if self.pack_loops[i] == t {
                return true
            }
        }

        return false
    }

    /// The canonical of the type argument `a` as written for a pack
    /// parameter. `T` in a loop over `...xs: T` is one element of the pack,
    /// which the canonical of `a`, one for `T` and `T...`, does not say.
    pub fn pack_argument(self, a: *Type) -> *Type? {
        var *g? = dyn_cast_if_present<GenericParamType>(a->canonical)
        if g == &null || isa<PackExpansionType>(a) || !self.in_pack_loop(a->canonical) {
            return a->canonical
        }

        return self.types->pack_element(unwrap!(g))
    }

    /// ## The library's fixed mode

    /// This TU is in one of the toolchain's libraries (builtin, std, ...).
    /// The one test every pass asks: a library
    /// the user cannot edit is neither linted nor compiled in the user's
    /// dialect (VisibilityFacts::is_library_tu). No TU (a hand-built
    /// context) falls back to the builtin root by fid.
    pub fn in_library(self) -> bool {
        if self.tu != &null {
            return is_library_tu(self.tu)
        }

        return !is_null_addr(self.g)
            && !is_null_addr(self.ctx)
            && self.g->is_builtin_fid(self.ctx->fid)
    }

    /// A library TU the command line does not name: the optimiser reports no
    /// remark or warning there, since the program cannot change the code.
    pub fn in_imported_library(self) -> bool {
        return self.in_library() && (self.tu == &null || !self.tu->root_input)
    }

    /// -fcxx-implicit-conv in the user's files; the library keeps the
    /// default (off), so its overloads resolve the same way in every build.
    pub fn cxx_implicit_conv_on(self) -> bool {
        return (!self.in_library()) && self.opts.on(self.opts.cxx_implicit_conv, false)
    }

    /// SC310W (`&x` where a pointer to const is expected) in the user's
    /// files; a library file is not one the user can edit.
    pub fn const_addr_lint_on(self) -> bool {
        return !self.in_library()
    }

    /// SC403W (a safe `*T` compared with `&null`) in the user's files,
    /// unless -Wno-nonnull-compare. A library file is not one the user can
    /// edit.
    pub fn nonnull_compare_lint_on(self) -> bool {
        if self.in_library() {
            return false
        }

        if is_null_addr(self.ctx) {
            return true
        }

        // a hand-built invocation leaves ci null
        var *ci = self.ctx->ci
        return is_null_addr(ci) || !ci->diag.wno_nonnull_compare
    }

    /// -funwind in the user's files; a library function is `noexcept`
    /// unless it is marked `@unwind`, whatever the user passes.
    pub fn unwind_all_on(self) -> bool {
        return (!self.in_library()) && self.opts.unwind_all
    }

    /// Inference runs in the user's files unless -fno-infer-purity; the
    /// library infers whatever the user passes, so its verdicts (and the
    /// attributes they print) are the same in every build.
    pub fn infer_purity_on(self) -> bool {
        return self.in_library() || self.opts.infer_purity
    }

    /// ## Implicit conversions

    /// The `@implicit op as` that converts `e` (implicit_convs), null when
    /// `e` is not converted. The one lookup of that table by expression:
    /// the call has no node, so every pass that judges a call asks here.
    pub fn implicit_conv_of(self, e: *Expr?) -> *FunctionDecl? {
        if e == &null || self.implicit_convs.empty() {
            return &null
        }

        var it = self.implicit_convs.find(e as usize as u64)
        if it == self.implicit_convs.end() {
            return &null
        }

        return it->second
    }

    /// ## Declarations a macro made

    /// Adds "in expansion of macro 'm!'" at the body text that wrote `d`'s
    /// name, when a macro expansion declared `d`; nothing otherwise. An
    /// operator has no name token (its `op` token is stored unwrapped), so
    /// it gets no note.
    ///
    /// Such a declaration's range is the invocation (every body token reads
    /// there), which is where its errors belong: the user wrote the
    /// invocation. The note is what points at the macro body.
    pub fn note_macro_origin(self, b: *DiagBuilder, d: *Decl?) {
        if d == &null || is_null_addr(self.ctx) {
            return
        }

        var name = decl_name_tok(d)
        var mac  = self.ctx->macro_invocation_name(name)
        if mac.size() == 0 {
            return
        }

        // A name passed as an argument was written inside the invocation the
        // error already points at: a note there says nothing new.
        var body = self.ctx->written_range(name)
        if !body.is_valid() || name.range.contains(body.start) {
            return
        }

        b->note(body.start, f"in expansion of macro '{mac}'")->child_first(body)
    }

    /// ## Conveniences (the every-node-hot ones only)

    pub fn imm_table(self) -> *ImmediateTable {
        return unwrap!(self.ctx->get_imm_table())
    }

    /// The triple the program is built for, as a diagnostic names it.
    pub fn target_name(self) -> string {
        var *ci = self.ctx->ci
        if is_null_addr(ci) {
            return "this target"
        }

        if ci->target.effective_triple.size() > 0 {
            return ci->target.effective_triple.copy()
        }

        return ci->target.triple.copy()
    }

    /// The compile targets the Microsoft C++ ABI (TargetOptions::ms_abi): its
    /// parameter destruction differs from Itanium's. Bit-fields are
    /// ms_bitfields' question, true on more targets.
    pub fn ms_abi(self) -> bool {
        var *ci = self.ctx->ci
        return !is_null_addr(ci) && ci->target.ms_abi()
    }

    /// Bit-fields are laid out by Microsoft's rule: every `-msvc` target,
    /// and every one the backend compiles as windows-gnu, MinGW and the
    /// COFF UEFI targets, whose C++ ABI is Itanium's in all else. What
    /// clang's defaultsToMsStruct() answers for the same triple.
    pub fn ms_bitfields(self) -> bool {
        if self.ms_abi() {
            return true
        }

        var *ci = self.ctx->ci
        return !is_null_addr(ci) && ci->target.backend_triple.ends_with("-windows-gnu")
    }

    /// Shorthand for the single most-requested canonical.
    pub fn builtin(self, b: BuiltinKind) -> *Type? {
        if is_null_addr(self.types) {
            return &null
        }

        return self.types->builtin(b)
    }

    /// THE canonical for a lang record at `args`. Concrete args go through
    /// the InstantiationRegistry, exactly as TypeResolve::_type_of_decl sends
    /// a written `Foo<i32>`: the instance then has a home TU, and EmitPlan
    /// emits its explicit instantiation and homed bodies there. A dependent
    /// use keeps the primary (a pattern, deferred to M2). TypeResolve and
    /// TypeUtil both build through here, so `[i32;]` written, `[i32;]` taken
    /// by a literal, and `Slice<i32>` spelled out are one identity.
    fn lang_record(self, k: WellKnownType, args: *[*Type]) -> *Type? {
        if is_null_addr(self.well_known) || is_null_addr(self.types) {
            return &null
        }

        var *d? = self.well_known->get(k)
        if d == &null {
            return &null
        }

        var *rep?            = NameLookup::representative(d)
        var gps              = decl_generic_params(rep)
        var trimmed: [*Type]
        var dep              = false
        // A trailing type pack takes every argument from its position on
        // (an instance carries its pack flat, InstanceEntry::args): trimming
        // to the parameter count would drop all but the pack's first.
        var take = gps.size()
        if take > 0 && !is_null_addr(gps[take - 1]) && gps[take - 1]->is_pack {
            take = args->size()
        }

        for var i: usize = 0; i < take && i < args->size(); ++i {
            var *a = (*args)[i]
            if is_null_addr(a) {
                return &null
            }

            if a->is_open_arg() || a->is_instantiation_dependent() {
                dep = true
            }

            trimmed.push(a)
        }

        var *inst? = rep
        if !dep && gps.size() > 0 && !is_null_addr(self.instances) && !is_null_addr(self.ctx) {
            var *e? = self.instances->instance_for(
                rep,
                unsafe &trimmed,
                self.ctx->fid,
                NameLookup::ctx_of(rep),
            )

            if e != &null {
                inst = unwrap!(e->decl)
            }
        }

        return self.types->record(inst, unsafe &trimmed)
    }

    /// The Null lang item's pattern, the enum every `T?` lowers to, or
    /// null: no builtin root bound it, or what it bound is no enum (a pass
    /// that needs it ICEs on that, with its own name). By identity, never
    /// by name: a user may declare an enum called Null.
    pub fn nullable_enum(self) -> *EnumDecl? {
        if is_null_addr(self.well_known) {
            return &null
        }

        var *nd? = self.well_known->get(WellKnownType::Null)
        if nd == &null {
            return &null
        }

        return dyn_cast_if_present<EnumDecl>(NameLookup::representative(nd))
    }

    /// The member of the Null lang item's layout that plays `role`
    /// (EnumLayoutLowering::_nullable_surface mints them; InterfaceEmitter
    /// writes them in C++), or null when the layout has none. Found by role
    /// on the PATTERN's layout, as MatchLowering finds the tag field: an
    /// instance shares it. The caller has checked the lang item is bound;
    /// `pass` names it in the ICEs for a lang item that is not the enum
    /// Lib/builtin declares, or that EnumLayoutLowering has not laid out.
    fn nullable_member(self, role: AdtRole, const pass: string) -> *FunctionDecl? {
        var *en? = self.nullable_enum()
        if en == &null {
            kairo::std::ice_fail(
                pass.copy() + ": the Null lang item is not an enum",
            )
        }

        var *lay? = dyn_cast_if_present<StructDecl>(en->adt_layout)
        if lay == &null {
            kairo::std::ice_fail(
                pass.copy() + ": the Null lang item has no layout; EnumLayoutLowering runs first",
            )
        }

        var found: *FunctionDecl? = null
        for var i: usize = 0; i < lay->methods.size(); ++i {
            var *m = lay->methods[i]
            if !is_null_addr(m) && m->adt_role == role {
                found = m
            }
        }

        return found
    }

    /// The tuple pattern of `arity` (TupleRecords, minted on first use),
    /// or null: no builtin root to home it in, or an arity outside
    /// [2, TUPLE_MAX_ARITY]. The root TU is the DeclContext the record
    /// is scoped in; found through the global table, never this TU's.
    fn tuple_pattern(self, arity: usize) -> *Decl? {
        if is_null_addr(self.g) {
            return &null
        }

        var fid = self.g->builtin_fid()
        if fid == u32::MAX {
            return &null
        }

        var *rctx? = self.g->get_context(fid)
        if rctx == &null || rctx->tu == &null {
            return &null
        }

        var *rtu? = rctx->tu
        return self.g->tuple_pattern(arity, unwrap!(rtu))
    }

    /// `(A, B, ..)` as `record(TupleN, [A, B, ..])`: THE canonical builder
    /// for a tuple, the same way lang_record is for a lang item. TypeResolve,
    /// LiteralTyping, StmtTyping and ArgumentDeduction all build through
    /// here, so a written `(i32, f64)`, one a literal takes and one a
    /// substitution produces are one identity with one registry entry
    /// (home TU, explicit instantiation). Null when the pattern is (see
    /// tuple_pattern) or an element is.
    fn tuple_record(self, args: *[*Type]) -> *Type? {
        if is_null_addr(args) || is_null_addr(self.types) {
            return &null
        }

        var *rep? = self.tuple_pattern(args->size())
        if rep == &null {
            return &null
        }

        var trimmed: [*Type]
        var dep              = false
        for var i: usize = 0; i < args->size(); ++i {
            var *a = (*args)[i]
            if is_null_addr(a) {
                return &null
            }

            if a->is_open_arg() || a->is_instantiation_dependent() {
                dep = true
            }

            trimmed.push(a)
        }

        var *inst? = rep
        if !dep && !is_null_addr(self.instances) && !is_null_addr(self.ctx) {
            var *e? = self.instances->instance_for(
                rep,
                unsafe &trimmed,
                self.ctx->fid,
                NameLookup::ctx_of(rep),
            )

            if e != &null {
                inst = e->decl
            }
        }

        return self.types->record(inst, unsafe &trimmed)
    }

    /// # Specialization bodies
    ///
    /// `instantiated_from` / pattern_of answer "which template is this an
    /// instance of": always the primary, which deduction and every
    /// lang-item test compare against. These answer the other question,
    /// "whose TABLE are this record's members in", which a partial
    /// specialization makes different. Only table readers ask it.

    /// The decl whose table holds `d`'s members: `d` itself when it has
    /// its own (a primary, a spec, a filled instance), else the partial the
    /// registry selected for it, else its primary.
    pub fn body_of(self, d: *Decl?) -> *Decl? {
        if d == &null {
            return &null
        }

        if !decl_is_instance(d) || decl_instantiated(d) {
            return d
        }

        var *pat? = self.selected_partial(d, &null)
        if pat != &null {
            return pat
        }

        var *p? = decl_instantiated_from(d)
        return if (p != &null) => (p) else => d
    }

    /// Whether the body that serves `d` was only ever declared, so `d` is
    /// usable through a pointer only: an instance asks the partial selected
    /// for it, else its primary (`struct <T, V> F` beside a defined
    /// `F<*T, V>`: `F<*i32, i8>` is complete, `F<i32, i8>` is not).
    fn only_forward(self, d: *Decl?) -> bool {
        return decl_only_forward(self.body_of(d))
    }

    /// Range of the declaration `d` takes its body from (body_of): the
    /// selected partial, else the primary, for an instance; `d`'s own
    /// otherwise; invalid for null. A range, not a decl, so a caller in a
    /// `<T: type>` body reads no nullable pointer.
    fn body_range(self, d: *Decl?) -> SourceRange {
        var *body? = self.body_of(d)
        if body == &null {
            return SourceRange::invalid()
        }

        return body->range
    }

    /// Note at the declaration `d` takes its body from, when that one has
    /// none; nothing when it has a body. An instance (`shown`, as the
    /// diagnostic spells it) is written nowhere, so it points at its
    /// selected partial, else its primary: the instance's own range is the
    /// primary's, which is the wrong place when a body-less partial serves it.
    pub fn note_no_body(self, b: *DiagBuilder, d: *Decl?, const shown: string) {
        var *body? = self.body_of(d)
        if body == &null || !decl_only_forward(body) {
            return
        }

        if !decl_is_instance(d) {
            self.note_never_defined(b, unwrap!(body))
            return
        }

        var rn = decl_name(body, self.ctx)
        b->note(
            body->range.start,
            f"'{shown}' takes its body from this declaration of '{rn}', which has none",
        )->child_first(decl_name_tok(body).range)
    }

    /// Note at `d`, a declaration no file defines, with its name labelled.
    pub fn note_never_defined(self, b: *DiagBuilder, d: *Decl) {
        b->note(
            d->range.start,
            f"'{decl_name(d, self.ctx)}' is forward-declared here and never defined",
        )->child_first(decl_name_tok(d).range)
    }

    /// No file of the build defines the Kairo function `f`: no link of its
    /// chain has a body, and no file holds an out-of-line definition of a
    /// function of its name. The files' out-of-line lists are the parser's,
    /// complete before any Sema runs, so the answer does not depend on
    /// whether the file defining `f` has merged its definitions yet: that
    /// file need not be imported by this one (`fn C::m` written beside a
    /// file that only imports C), and may still be in its own Sema. By name
    /// only, so a definition that turns out to be another overload counts
    /// as one: never a false error.
    pub fn defined_nowhere(self, f: *FunctionDecl) -> bool {
        if f->has_definition() || f->has_body() || is_null_addr(self.g) {
            return false
        }

        var name = decl_name(f, self.ctx)
        var fids = self.g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            var *ctx? = self.g->get_context(fids[i])
            if ctx == &null || ctx->tu == &null || unwrap!(ctx->tu)->is_foreign {
                continue
            }

            var *ool = &unwrap!(ctx->tu)->out_of_line
            for var k: usize = 0; k < ool->size(); ++k {
                var *d? = *ool->get(k)
                if d == &null {
                    continue
                }

                // The definition's tokens are its file's: decl_ctx would
                // read them through the class it is attached to.
                if SemaContext::_spelled_in(unwrap!(d), unwrap!(ctx)) == name {
                    return false
                }
            }
        }

        return true
    }

    /// A file outside this file's import closure writes a specialization
    /// (`fn <> name<...>`) named `name`, at its top level, in a module
    /// block or in an extension. With `member`, for a method of a generic
    /// record, a member `name` of an extension of one instance (`extend
    /// G<u8> { fn name ... }`) counts too: it replaces the method's body
    /// there. The target may be an alias of the instance, so every extension
    /// with no generic parameters counts. Such a file may not have paired its
    /// specializations yet when this file is checked (groups run in import
    /// order), so only its parser's tree is read, and by name only: a
    /// specialization of another primary of that name counts, never a
    /// false error. Inside the closure every specialization is paired, so
    /// the caller asks the pairing (Speller::served_spec) instead. A file of
    /// a later input is not parsed yet and answers nothing
    /// (SemaOptions::several_actions).
    pub fn spec_named_unreached(self, const name: string, member: bool) -> bool {
        if !self._far_read {
            self._far_read = true
            self._read_far_specs()
        }

        return name in self._far_specs || member && name in self._far_members
    }

    priv fn _read_far_specs(self) {
        if is_null_addr(self.g) {
            return
        }

        var me   = self.ctx->fid
        var fids = self.g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            if fids[i] == me || self.imports_reach(me, fids[i], false) {
                continue
            }

            var *ctx? = self.g->get_context(fids[i])
            if ctx == &null || ctx->tu == &null || unwrap!(ctx->tu)->is_foreign {
                continue
            }

            // A file the driver found to write neither a specialization nor
            // an extension has nothing to read, and its own Sema may be
            // rewriting its lists on another thread.
            var *tu = unwrap!(ctx->tu)
            if tu->no_extensions {
                continue
            }

            for var k: usize = 0; k < tu->dc_decls.size(); ++k {
                self._spec_names_in(*tu->dc_decls.get(k), unwrap!(ctx))
            }

            var *prog? = tu->program
            for var k: usize = 0; prog != &null && k < prog->items.size(); ++k {
                var *item = prog->items.get(k)
                if !is_null_addr(item) && item->get_kind() == TopLevelKind::Stmt {
                    self._spec_names_under(item->as_stmt(), unwrap!(ctx))
                }
            }
        }
    }

    /// `d`'s name as the file of `ctx`, which writes `d`, spells it. An
    /// operator has no name token.
    priv static fn _spelled_in(d: *Decl, ctx: *ASTContext) -> string {
        var *f? = dyn_cast<FunctionDecl>(d)
        return if f != &null && unwrap!(f)->is_operator => decl_name(d)
               else => ctx->get_spelling(decl_name_tok(d))
    }

    /// Files the names of the specializations `d` is or holds.
    priv fn _spec_names_in(self, d: *Decl?, ctx: *ASTContext) {
        if d == &null {
            return
        }

        var *f? = dyn_cast<FunctionDecl>(d)
        if f != &null {
            if f->spec_kind == SpecKind::Explicit {
                self._far_specs.push(SemaContext::_spelled_in(unwrap!(d), ctx))
            }

            return
        }

        var *x? = dyn_cast<ExtensionDecl>(d)
        if x != &null {
            var one = decl_generic_params(x).size() == 0
            for var i: usize = 0; i < x->methods.size(); ++i {
                self._spec_names_in(x->methods[i], ctx)
                if one {
                    self._far_members.push(
                        SemaContext::_spelled_in(x->methods[i], ctx),
                    )
                }
            }

            return
        }

        var *m? = dyn_cast<ModuleDecl>(d)
        if m != &null {
            for var i: usize = 0; i < m->dc_decls.size(); ++i {
                self._spec_names_in(*m->dc_decls.get(i), ctx)
            }

            return
        }

        var *g? = dyn_cast<VisibilityGroupDecl>(d)
        if g != &null {
            for var i: usize = 0; i < g->members.size(); ++i {
                self._spec_names_in(g->members[i], ctx)
            }

            return
        }

        var *b? = dyn_cast<EvalBlockDecl>(d)
        if b != &null {
            for var i: usize = 0; i < b->body.size(); ++i {
                self._spec_names_in(b->body[i], ctx)
            }

            self._spec_names_under(b->stmt, ctx)
        }
    }

    /// _spec_names_in of what an `eval if` or `eval for` declares, in every
    /// branch: a file whose Sema has not run yet still holds them all.
    priv fn _spec_names_under(self, s: *Stmt?, ctx: *ASTContext) {
        var ds: [*Decl]
        eval_stmt_decls(s, &ds)
        for var i: usize = 0; i < ds.size(); ++i {
            self._spec_names_in(ds[i], ctx)
        }
    }

    /// The partial instance node `d`'s body comes from, or null
    /// (InstantiationRegistry::pattern_of), its parameters' bindings
    /// appended to `out`. A selection that waits on a conformance is
    /// settled first, so every reader in Sema sees a final one.
    pub fn selected_partial(self, d: *Decl?, out: *[*Type?]?) -> *Decl? {
        if is_null_addr(self.instances) {
            return &null
        }

        var waits = false
        var *pat? = self.instances->pattern_of(d, out, &waits)
        if !waits {
            return pat
        }

        self.settle_entry(self.instances->entry_of(d))
        return self.instances->pattern_of(d, out)
    }

    /// Answer the conformance conjuncts instance `e`'s selection waits on
    /// (InstanceEntry::pending) and select again. Outside the registry's
    /// lock: the oracle's test reads and writes the row table. A round
    /// answers the conjuncts the clauses reach; one behind an unanswered
    /// conjunct is reached in the next round.
    fn settle_entry(self, e: *InstanceEntry?) {
        if e == &null || is_null_addr(self.instances) {
            return
        }

        for var i: usize = 0; i < self._settling.size(); ++i {
            if self._settling[i] == e {
                return
            }
        }

        self._settling.push(e)
        self._settle_rounds(e)
        self._settling.pop()
    }

    priv fn _settle_rounds(self, e: *InstanceEntry) {
        for var round: u32 = 0; round < 16; ++round {
            if !self.instances->selection_pending(e) {
                return
            }

            var qs = PartialQuestions()
            self.instances->questions(e, &qs)
            var *oracle? = self.partial_oracle
            // A context made for a TU already past T has no flag to set.
            var ready = self.conformance_ready
                || (self.phase as u8) >= (SemaPhase::TypesResolved as u8)
            // a size nobody can give yet is left open, not recorded: the
            // first answer an entry holds stays, and a cycle of imports can
            // ask before the record's file resolved its fields
            var kept  = PartialQuestions()
            var stuck = false
            for var i: usize = 0; i < qs.at.size(); ++i {
                var binds: [*Type?]
                qs.binds_of(i, &binds)
                var measure = !isa<ConstraintExpr>(qs.at[i])
                if oracle != &null && (measure || ready) {
                    qs.v[i] = oracle->answer(qs.spec[i], qs.at[i], &binds)
                    if measure && !ready && qs.v[i] < 0 {
                        stuck = true
                        continue
                    }
                } else if oracle != &null {
                    qs.v[i]     = 1
                    qs.early[i] = true
                    self.note_early_partial(e, SourceRange::invalid())
                }

                kept.add(qs.spec[i], qs.at[i], binds)
                kept.v[kept.v.size() - 1]         = qs.v[i]
                kept.early[kept.early.size() - 1] = qs.early[i]
            }

            self.instances->settle(e, &kept, false)
            if stuck {
                return
            }
        }
    }

    /// `e`'s selection may take an assumed answer here; `at` is where it
    /// is named, when the caller knows. The first range given is kept.
    fn note_early_partial(self, e: *InstanceEntry, at: SourceRange) {
        for var i: usize = 0; i < self.early_partials.size(); ++i {
            if self.early_partials[i] == e {
                if !self.early_partials_at[i].start.is_valid() {
                    self.early_partials_at[i] = at
                }

                return
            }
        }

        self.early_partials.push(e)
        self.early_partials_at.push(at)
    }

    /// The SC158N text for instance `e`'s undecided partial selection.
    fn undecided_partial_note(self, e: *InstanceEntry) -> string {
        if e->undecided_conformance {
            return "its 'requires' clause names a conformance that cannot be decided for these arguments here; a member that would meet the interface may not be visible in this file"
        }

        if e->undecided_measure {
            return "its 'requires' clause reads the 'sizeof' or 'alignof' of a type whose layout is not known here: a C++ type, a generic instance that is not zero-sized, or a class with a base"
        }

        return "its 'requires' clause is decided at compile time only from literals and the 'sizeof' / 'alignof' of builtins, pointers and arrays of them"
    }

    /// The decl whose table holds the members of record type `t`, or null
    /// for a non-record. A DEPENDENT use of a primary (`Store<*P>`: an
    /// extension's receiver, a partial's own Self) has no instance to carry
    /// a selection, so it is matched here, its parameters opaque.
    fn record_body(self, t: *Type?) -> *Decl? {
        var *u? = canon_unqual(t)
        if u == &null || !isa<RecordType>(u) {
            return &null
        }

        var *r  = cast<RecordType>(u)
        var *d? = r->decl
        if d == &null {
            return &null
        }

        if decl_is_instance(d) {
            return self.body_of(d)
        }

        var binds: [*Type?]
        var *sel?           = self.record_partial(t, &binds)
        return if (sel != &null) => (sel) else => d
    }

    /// The partial `rec`'s members come from, with its parameters'
    /// bindings in `out`; null when they come from the primary or an
    /// explicit spec (whose parameters, if any, bind positionally).
    fn record_partial(self, rec: *Type?, out: *[*Type?]) -> *Decl? {
        var *u? = canon_unqual(rec)
        if u == &null || !isa<RecordType>(u) || is_null_addr(self.instances) {
            return &null
        }

        var *r  = cast<RecordType>(u)
        var *d? = r->decl
        if d == &null {
            return &null
        }

        if decl_is_instance(d) {
            return self.selected_partial(d, out)
        }

        return self.instances->partial_of_use(r, out)
    }

    /// Errors produced since sema began.
    fn error_delta(self) -> u32 {
        return self.diag->error_count() - self.error_count_base
    }

    fn errored(self) -> bool {
        return self.error_delta() > 0
    }
}
