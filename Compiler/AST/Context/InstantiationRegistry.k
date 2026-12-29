/// --- The Kairo Project ---------- AST/Context/InstantiationRegistry.k --- ///
///
/// THE instantiation registry: (primary, canonical args) -> the decl
/// that IS that instance. One per build, beside the canonical type
/// store, for the same reason: RecordType::decl is a pointer identity
/// and pointers only compare inside one domain.
///
///   \detail
///     Compiler/Spec/Pipeline.md hard invariant #12. A CONCRETE `Foo<i32>` has
///     exactly one
///     decl behind it for the whole build:
///
///       - an EXPLICIT full specialization the user wrote
///         (`class <> Foo<i32> { ... }`), registered by T once its spec_args
///         are canonical; or
///       - an IMPLICIT instantiation node, created HERE on first mention: the
///         primary's DeclKind, `spec_kind = Instantiated`,
///         `instantiated_from = primary`, empty body, own (empty) table. M2
///         fills it. The partial specialization its args select, if any, is
///         chosen here at mint (_select) and kept on the entry (`pattern`,
///         `pattern_args`); `instantiated_from` stays the primary. Until M2
///         name lookup walks that body: the partial, else the primary
///         (MemberLookup::_walk_record, SemaContext::body_of).
///
///     Dependent uses (`Foo<T>`, `Self` in a generic body) never come here:
///     their RecordType::decl is the primary (a pattern), and that is what
///     "deferred" means (#5). Partial specializations never back a RecordType
///     at all; they are patterns, kept per primary for the selection at mint.
///
///     The node is created at NAMING time, not at instantiation time, for the
///     same reason Clang does it: the type needs a decl to point at the moment
///     it exists, and retargeting RecordType::decl later would break the
///     pointer identity everything after T keys on.
///
///   \par Order (M1, Compiler/Spec/Generics.md#m1-enumeration)
///     Every entry is inserted into one worklist as it is minted, whoever
///     mints it, at its request key (see "Order" below: the order a
///     one-thread Sema would have minted it in, whichever thread mints
///     first); the discovery fixpoint (ConformanceChecking::discover, run
///     by each TU's checks and again by M1, Sema.k::_stage_mono_collect)
///     drains its live entries, walking each one's reach. That order, not
///     the hash table's, is the registry's iteration order. An instance a
///     generic body reaches is linked to the instance that reached it
///     (InstanceEntry::reached), which is how a plan holding the outer one
///     homes or `extern`s the inner one, named in no tree.
///
///   \par Arena / threading
///     Own arena: an implicit node first named by fid A is referenced by every
///     importer of A and must outlive A's ast_alloc reset. Mutex-guarded: the
///     typed checks of TUs that do not import each other run on pool workers
///     and two of them WILL name `Vec<i32>` at once.
///     The arena is shared() under `_arena_mu`, not `_mu`: a shell's own
///     lists (dc_decls, annotations) allocate from it too, and their writer
///     is not this class: ForeignInstantiate fills an imported template's
///     shell under its own lock while another worker mints an entry here
///     under `_mu`. Both bumped one arena at once and handed out the same
///     bytes: an entry's `args` overwritten by a shell's slab.
///     Read-only while an action's codegen runs (FrontendAction::_codegen
///     brackets it with freeze / thaw): nothing mints after Sema, so readers
///     take no lock then, and a writer called in that span is an ICE.
///
///   Layer: AST/Context. Imports AST only, never Sema (cycle rule).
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
ffi "c++" import "Native/AddrRanges.hh"
ffi "c++" import "llvm/Support/Allocator.h"
ffi "c++" import "Native/Placement.hh" // construct_at, via ArenaCleanups::make
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::CanonicalTypes::{
    CanonicalTypeStore,
    canon_hash_ptr,
    canon_hash_u64,
}
import AST::Context::DeclContext::{
    DC_DECLS_SLAB,
    DeclContextKind,
}
import AST::Context::DepLog::dep_log_current
import AST::DeclFacts::{
    decl_generic_params,
    decl_is_imported,
    decl_is_instance,
    decl_is_requirement,
    decl_pattern,
    decl_requires_clause,
    decl_set_has_partials,
    decl_spec_args,
    decl_spec_kind,
    payload_enum_of,
    representative,
    tuple_decl_of,
}
import AST::Kind::DeclKind::DeclKind
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QualifiedType,
    RecordType,
    canon_unqual,
    type_word,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    GenericParamDecl,
    ImportDecl,
    InterfaceDecl,
    ModuleDecl,
    ParamDecl,
    SpecKind,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    BinaryOperatorExpr,
    ConstraintExpr,
    InitField,
    ParenExpr,
    SizeOfExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
    TypeExpr,
}
import Location::SourceRange::SourceRange
import Memory::ArenaAllocator::ArenaAllocator
import Memory::ArenaCleanups::{
    ArenaCleanups,
    HeapOwner,
}
import Memory::SmallList::push_small
import Native::Thread::{
    sema_fill_record,
    sema_mint_counter,
    sema_mint_rank,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind
import std
import std::io

/// `(conformer, interface)` and, for each of the interface's OWN
/// requirements, the decl that implements it (Compiler/Spec/Generics.md#partial-selection, "The
/// conformance table"). Sema records the decls and nothing else;
/// EmitWitness decides from their spellings whether the row needs a
/// specialization (Compiler/Spec/Witnesses.md#when-a-row-needs-a-specialization).
///
///   Kept here, beside the instances, for the reason the registry is one
///   per build: a row TU A found is the row every TU holding the same
///   instance needs, and it is keyed on canonical pointers, which compare
///   only inside one domain.
pub class ConformanceRow derives HeapOwner {
    pub var conformer:  *Type? = null ///< canonical, unqualified: `Metric`, `i32`.
    pub var iface:      *Type? = null ///< the canonical interface instance (a RecordType).
    pub var iface_decl: *Decl? = null ///< its InterfaceDecl's representative.
    /// The `impl` that declared it (`class X impl I`, `extend X impl I`), or
    /// null for a STRUCTURAL row found at a use.
    pub var declared: *Decl? = null
    /// Parallel to `iface_decl`'s methods: the implementing decl, or null
    /// where the conformer has none (then `ok` is false).
    pub var witnesses: FrozenList<*Decl?>
    /// Parallel to `witnesses`: the requirement each implements (the
    /// interface's composed list), for the checks that hold a witness to its
    /// requirement (PanicEffectChecking: its panic set within the
    /// requirement's).
    pub var reqs: FrozenList<*Decl>
    /// A witness that is a GENERIC extension's member is called with the
    /// extension's arguments, as the conformer binds them (`extend <E>
    /// Wrap<E>` met by `Wrap<i32>`: E := i32): flat, `ext_arg_count[i]` of
    /// them per witness, in witness order, zero for any other.
    pub var ext_args:      FrozenList<*Type>
    pub var ext_arg_count: FrozenList<usize>
    /// Parallel to `witnesses`: the interface instance requirement i came
    /// through, at THIS row's arguments (`interface <T> F derives
    /// Container<T>` met as `F<i32>`: Container<i32>). The composed list
    /// keeps a source in the composing interface's own parameters, which
    /// codegen cannot substitute; a specialization spells the requirement
    /// through this instance instead.
    pub var sources: FrozenList<*Type>
    /// Parallel to `witnesses`: for an associated-type requirement, the
    /// type the conformer supplies (its alias, or the default an explicit
    /// conformance takes; Substitution::assoc_witness), null for any other
    /// requirement. Its witness is the alias decl, or the requirement
    /// itself for a default. EmitWitness spells it as the specialization's
    /// member type.
    pub var assoc_types: FrozenList<*Type?>
    /// The rows proving each supplied associated type meets that
    /// associated type's own bounds (`type Item impl Holder`, Item := Purse:
    /// `Purse impl Holder`). They are this row's facts too: a body bounded
    /// by the interface reaches members through the associated type, and
    /// those spell the bound's witness at the supplied type, so EmitPlan
    /// admits them wherever it admits this row.
    pub var assoc_rows: FrozenList<*ConformanceRow>
    /// The rows the bounds of a witness's extension rest on at this row's
    /// arguments (`extend <I impl DoubleEnded> Filter<I> impl DoubleEnded`
    /// met by `Filter<Map<S, U>>`: `Map<S, U> impl DoubleEnded`). The
    /// specialization's forwarders call the extension's members there, and
    /// C++ checks their bounds where the forwarder is written, so EmitPlan
    /// admits them wherever it admits this row.
    pub var bound_rows: FrozenList<*ConformanceRow>
    /// A concrete row that a GENERIC declared row (`extend <E> Wrap<E> impl
    /// I`, conformer over its own parameters) covers: same witnesses, its
    /// conformer and interface at this row's arguments, or null. EmitPlan
    /// admits that row's partial specialization in place of a full one.
    pub var covered_by: *ConformanceRow? = null
    /// A fixed-array conformer met through its slice view: the const view
    /// `[const T;]` whose members are its witnesses (an array declares
    /// none), or null. The specialization builds the view over the array
    /// for each witness that is the view's member.
    pub var view: *Type? = null
    pub var ok:   bool   = false
    /// The TUs (fids) this row is USABLE in, as far as any has asked: its
    /// implementing decls are in that TU's transitive import set, the
    /// extension-visibility rule (Compiler/Spec/Generics.md#partial-selection, Visibility; Compiler/Spec/Generics.md
    /// D7). The row itself is a program-wide fact: codegen emits it in
    /// every TU holding an instance that binds it, whatever that TU imports.
    /// This is the per-TU filter Sema's lookup applies to it. The
    /// declaring TU first, then each one that found it visible, in the
    /// order they asked. Writer: row_mark_visible, under the lock.
    pub var seen_by: [u32]
    /// A DETACHED row only (row_detached, never in the table): the
    /// requirement match for one TU that could not use the table's row.
    /// `hidden` is an implementing decl the match skipped because the TU
    /// cannot see it (the reason it is not ok), `clash` the table's row when
    /// the match found a DIFFERENT implementation that this TU can see: one
    /// conformance with two implementations, which C++ cannot hold (ODR).
    pub var hidden: *Decl?           = null
    pub var clash:  *ConformanceRow? = null
    /// A DETACHED row only: no TU can use a conformance here, yet the C++
    /// concept alone would hold, since it sees a member that is not public or
    /// is `@unavailable`, takes a constructor by conversion and leaves a
    /// generic requirement out, or the witness of a generic declaration
    /// stands for the conformer whatever its clause says
    /// (ConformanceChecking::_stands). An instance whose `eval if` asks for
    /// it carries the row (InstanceEntry::rows), and so does the conformer
    /// itself in the second case. The row's specialization, with no member but
    /// the mark (LowerTargets::witness_refused), turns the test false
    pub var refused: bool = false
    /// Parallel to `witnesses` once WitnessBodyLowering ran for the row
    /// (`bodies_done`; empty before): the member's body as lowered Kairo
    /// where the conformer meets the requirement with no member to call (an
    /// enum with payloads by the variant held, a tuple element-wise), else
    /// null. Built by a TU that sees the row (`seen_by`), after the enum
    /// is laid out, as a function of that TU, so its names spell through
    /// that TU's table; EmitWitness prints it as the member's body. Writer:
    /// row_set_bodies, under the lock.
    pub var bodies:      [*FunctionDecl?]
    pub var bodies_done: bool             = false
    pub fn ConformanceRow(self) { }

    /// Witness `i`'s body (`bodies`), or null.
    pub fn body_of(self, i: usize) -> *FunctionDecl? {
        return if (i < self.bodies.size()) => (self.bodies[i]) else => &null
    }

    /// The conformer's `==` and `hash` are bodies of their own
    /// (`bodies`), never a builtin operator: a tuple or an enum with payloads.
    pub fn bodied(self) -> bool {
        return tuple_decl_of(self.conformer) != &null || payload_enum_of(self.conformer) != &null
    }

    /// Element type `t` of this tuple row meets requirement `m` with the
    /// requirement itself, a builtin's own operator, per its row in
    /// bound_rows: compared in place, with no witness call.
    pub fn in_place(self, t: *Type?, m: *Decl?) -> bool {
        for var i: usize = 0; i < self.bound_rows.size(); ++i {
            var *br = self.bound_rows[i]
            if canon_unqual(br->conformer) != canon_unqual(t) {
                continue
            }

            if br->bodied() {
                return false
            }

            for var j: usize = 0; j < br->reqs.size() && j < br->witnesses.size(); ++j {
                if representative(br->reqs[j]) == representative(m) {
                    return br->witnesses[j] != &null && decl_is_requirement(br->witnesses[j])
                }
            }
        }

        return false
    }

    /// Witness `i`'s extension arguments, appended to `out`.
    pub fn ext_args_of(self, i: usize, @inout out: [*Type]) {
        var at: usize = 0
        for var k: usize = 0; k < i && k < self.ext_arg_count.size(); ++k {
            at += self.ext_arg_count[k]
        }

        if i >= self.ext_arg_count.size() {
            return
        }

        for var k: usize = 0; k < self.ext_arg_count[i]; ++k {
            out.push(self.ext_args[at + k])
        }
    }
}

/// One step of a `requires` clause evaluated by InstantiationRegistry
/// (requires_holds): `v` when `known`.
pub struct PartialPredValue {
    pub var known: bool = false
    pub var v:     i64  = 0
}

/// Answers the conformance conjuncts (`P impl I`) of a partial
/// specialization's `requires` clause. The registry cannot: a conformance
/// is Sema's to test, and the test reads and writes the row table, which
/// selection's lock guards. So selection leaves the instance waiting
/// (InstanceEntry::pending), and Sema asks its oracle with no lock held
/// and hands the answers back (SemaContext::settle_entry).
pub class PartialOracle {
    pub fn PartialOracle(self) { }

    /// Node `at` of `spec`'s clause, `spec`'s parameters at `binds`
    /// (InstanceEntry::pattern_args layout). A conjunct (`P impl I`): 1
    /// holds, 0 does not. A `sizeof` or `alignof`: the number. -1 cannot be
    /// decided.
    pub virtual fn answer(self, spec: *Decl, at: *Expr, binds: *[*Type?]) -> i64 {
        return -1
    }
}

/// Why ValueOracle gave no value.
pub class BuiltValue {
    /// A generic parameter decides: the instance says.
    pub var depends: bool = false
    /// A type it needs is not resolved yet: asked later it may have one.
    pub var early: bool = false
    /// It has none anywhere: the body divides by zero, reads past an array, or
    /// reaches a failed assertion or a panic.
    pub var wrong: bool = false
    /// The statement or expression evaluation stopped at, and why.
    pub var at:  SourceRange = SourceRange::invalid()
    pub var why: string

    pub fn BuiltValue(self) { }
}

/// Runs an `eval` constructor written in a generic value argument, which
/// an instance is named by the fields of, and an eval fn called in one or in
/// an array length, which is its value, and resolves a record a `sizeof` in
/// one measures. The registry and the checks hold value nodes only; the
/// bodies are Sema's to read.
pub class ValueOracle {
    /// Calls running, and the statements, calls and element writes of the
    /// outermost one.
    pub var depth: u32 = 0
    pub var steps: u64 = 0

    pub fn ValueOracle(self) { }

    /// Constructor call, object or eval fn call `v` with every part a value;
    /// null, with `out` set, when it has none here.
    pub virtual fn build(self, v: *TypeExpr, out: *BuiltValue) -> *Type? {
        out->depends = true
        return &null
    }

    /// The number array length `e` is when only the value walk computes it
    /// (a `sizeof`, an eval fn's call), into `out`. False: it is none here.
    pub virtual fn length(self, e: *Expr, out: *u64) -> bool {
        return false
    }

    /// The integer expression `e` is when only the value walk computes it
    /// (an eval fn's call over literals, an eval constant it reads): its
    /// sign into `neg` and its magnitude into `mag`. False: it is none here,
    /// and `out` says where it stopped and why.
    pub virtual fn integer(self, e: *Expr, neg: *bool, mag: *u64, out: *BuiltValue) -> bool {
        return false
    }

    /// `e` computes `extent`, the value node of an array's length
    /// (FixedArrayType::extent_param), whatever the instance.
    pub virtual fn is_length(self, e: *Expr, extent: *Type) -> bool {
        return false
    }

    /// Everything the size of record `t` is read from is known, resolved now
    /// when the walk has not reached it. False: its size is not known here.
    pub virtual fn laid_out(self, t: *Type) -> bool {
        return false
    }
}

/// The conjuncts and size queries an instance's selection waits on, or was
/// answered with: question i is node `at[i]` of partial `spec[i]`'s
/// clause, its parameters at the run of `binds` that starts at
/// `bind_at[i]`. `early[i]` says the answer was assumed, before a
/// conformance could be tested (SemaContext::conformance_ready).
pub class PartialQuestions {
    pub var spec:    [*Decl]
    pub var at:      [*Expr]
    pub var v:       [i64]
    pub var early:   [bool]
    pub var binds:   [*Type?]
    pub var bind_at: [usize]

    pub fn PartialQuestions(self) { }

    pub fn add(self, spec: *Decl, at: *Expr, const binds: [*Type?]) {
        self.spec.push(spec)
        self.at.push(at)
        self.v.push(-1)
        self.early.push(false)
        self.bind_at.push(self.binds.size())
        for var i: usize = 0; i < binds.size(); ++i {
            self.binds.push(binds[i])
        }
    }

    /// Question `i`'s bindings, appended to `out`.
    pub fn binds_of(self, i: usize, @inout out: [*Type?]) {
        var end = if (i + 1 < self.bind_at.size()) => (self.bind_at[i + 1])
                  else => self.binds.size()
        for var k = self.bind_at[i]; k < end; ++k {
            out.push(self.binds[k])
        }
    }
}

/// What one evaluation of a partial's clause met (_pred): `entry` holds
/// the answers so far, `open` collects the conformance conjuncts and size
/// queries nobody answered yet, `conformance` says an answered conjunct
/// was undecidable and `measured` that an answered size query was.
class PartialPredCtx {
    pub var entry:       *InstanceEntry? = null
    pub var open:        [*Expr]
    pub var conformance: bool            = false
    pub var measured:    bool            = false

    fn PartialPredCtx(self) { }
}

/// One pattern match in progress (_match): a type per parameter that is
/// not a pack, and the pack's elements once an expansion bound them.
class PartialMatch {
    pub var one:        [*Type?]
    pub var pack:       [*Type]
    pub var pack_bound: bool     = false

    fn PartialMatch(self) { }
}

/// What _select reports beside the partial it picks. `entry` and `ask`
/// are inputs: the instance whose conformance answers apply (none for a
/// dependent use), and where to list the conjuncts it still waits on.
class PartialSelection {
    pub var entry:       *InstanceEntry?    = null
    pub var ask:         *PartialQuestions? = null
    pub var amb_a:       *Decl?             = null
    pub var amb_b:       *Decl?             = null
    pub var undecided:   *Decl?             = null
    pub var conformance: bool               = false ///< `undecided`'s clause holds an undecidable conformance.
    pub var measured:    bool               = false ///< `undecided`'s clause holds a size or alignment nobody could give.
    pub var pending:     bool               = false

    fn PartialSelection(self) { }
}

/// An InstanceEntry's one-shot facts: each goes true once per build,
/// for the first claimant only (InstantiationRegistry::claim). T and
/// the driver's Conformance meet the same build-wide entry, so a plain
/// check-then-set let two of them both report SC157E / SC158E, or both
/// compute its panic facts. Every claim is the driver's, in group
/// order: a parallel T front only records the mention, and the driver
/// claims it at the group's turn (FrontendAction::_settle_once).
///
/// The last four are sweeps' latches: each TU's sweep asks
/// InstantiationRegistry::pending for the entries still open for it
/// instead of walking the whole registry, which grows with every TU.
pub enum InstanceLatch derives u8 {
    Ambiguity = 0, ///< ambiguity_reported: SC157E at a naming site.
    Undecided,     ///< undecided_reported: SC158E at a naming site.
    PanicChecked,  ///< panic_checked: PanicEffectChecking asked its `try` arms.
    PanicDone,     ///< panic_done: PanicInstances computed its panic facts and fmt names.
    ExtentChecked, ///< extent_checked: ArrayIndexCheck sized its list literals.
    LayoutSwept,   ///< layout_swept: EnumLayoutQuery::sweep wrote its final layout.
}

/// Where an InstanceEntry is in M1's discovery (Compiler/Spec/Generics.md#m1-enumeration):
/// minted (nothing has needed it: a losing candidate's substitution,
/// say, whose bounds must not be checked), live (a use needs it; its
/// reach not walked yet: drain hands it out), walked (its reach is in
/// the registry and bound-checked). Forward only, under the registry
/// lock: mark_live, set_checked. The one way back is a live check's
/// re-arm (Sema/Incremental/Retract.k), which runs with nothing else
/// in flight. `depth` stays the chain length, nonzero exactly when
/// the entry is past Minted (_check_live). `failed` is not a state of
/// this: it is the bounds verdict, written by mark_failed only and
/// read without the lock by Conformance, which mark_live must not
/// race on the same byte.
pub enum InstLiveness derives u8 {
    Minted = 0,
    Live,
    Walked,
}

/// The layout predicted for a generic ADT's instance. The values are the
/// encoding of InstanceEntry::adt_shape.
pub enum AdtShape derives u8 {
    Unknown = 0,
    Tagged,
    NicheFilled,
}

/// How a SiteGuard's condition guards its site.
pub enum GuardKind derives u8 {
    WhenTrue = 0, ///< the site runs only where `cond` holds.
    WhenFalse, ///< the site runs only where `cond` does not hold.
    After, ///< it follows `stmt`, an `if` on `cond`: it runs only on a path that falls out of it.
}

/// A condition around a site in a generic body that an instance may decide
/// (ConformanceChecking::site_ruled_out). A site only an instance can judge
/// is filed with each `eval if` branch it sits in, since an instance has
/// only the branches it takes; a division with every condition that keeps it
/// from running.
pub class SiteGuard {
    pub var owner:   *Decl?    = null                ///< as ExtentLiteral::owner.
    pub var kind:    GuardKind = GuardKind::WhenTrue
    pub var cond:    *Expr?    = null
    pub var stmt:    *Stmt?    = null                ///< the `if` of an After guard.
    pub var eval_if: bool      = false               ///< a branch of an `eval if`.

    pub fn SiteGuard(self) { }
}

/// A place in a generic function's body that every call of an instance
/// reaches once the instance takes the `eval if` branches in `path`: a
/// recorded ExtentLiteral, or a call whose arguments only an instance knows
/// (`callee`). No run-time condition is on the way (ArrayIndexCheck's
/// SureCode), so what is wrong there is wrong in every program that calls
/// the instance.
pub class SureSite {
    pub var path:   [SiteGuard] ///< each the condition of an `eval if`, outermost first.
    pub var site:   u64               = 0 ///< ExtentLiteral::site; 0 for a call.
    pub var callee: *Decl?            = null
    pub var args:   FrozenList<*Type> ///< the call's CallExpr::dep_args.
    pub var at:     SourceRange       = SourceRange::invalid()
    pub var branch: bool              = false ///< inside an `eval if`, so not live by it.

    pub fn SureSite(self) { }

    pub fn copy(const self) -> Self {
        var out = SureSite()
        out.path   = self.path.copy()
        out.site   = self.site
        out.callee = self.callee
        out.args   = self.args
        out.at     = self.at
        out.branch = self.branch
        return out
    }
}

/// A site in a generic body judged only at an instance: a list literal
/// that is a fixed array whose extent is a value parameter's (`var a:
/// [i32; N] = [1, 2, 3]`), whose length is checked once N is known, or
/// (`hole`) a deferred f-string hole (FormatHole::dep), whose formatter is
/// chosen once its type is. Recorded by ArrayIndexCheck where the body is
/// typed, read at each instance (ExtentInstanceCheck), which may be in a
/// later TU, after the body was lowered. A lane form over a type parameter
/// (`lane_form`) is the third kind: its lane rules wait for the instance.
/// A division by `sizeof` of a type parameter (`div`) is the fourth:
/// it divides by zero at an instance where that type is zero-sized.
pub class ExtentLiteral {
    pub var owner: *Decl? = null ///< representative of the generic whose instances bind the extent.
    pub var type_: *Type? = null ///< the literal's canonical type at the pattern; a hole's value type, qualifiers kept.
    pub var count: usize  = 0 ///< the literal's elements; 0 for a hole.
    /// `[x; N]` as `[T; N]` (ListLiteralExpr::repeat_extent): as many
    /// elements as the array has, whatever N is.
    pub var fills: bool        = false
    pub var at:    SourceRange
    /// The node its SiteGuards are filed under.
    pub var site: u64 = 0
    /// The method with a `requires` clause the site is in: an instance
    /// whose arguments make the clause false has no such method.
    pub var member: *Decl? = null
    pub var hole:   bool   = false
    /// A lane form whose type argument only an instance knows: its
    /// LaneFormKind + 1, 0 for any other site; `type_` is that argument.
    pub var lane_form: u8 = 0
    /// A shuffle index that names a value parameter: `type_` is its value
    /// node, `count` is `2N`, or 0 when only the instance knows N.
    pub var lane_index: bool = false
    /// `p - q` on pointers to `type_`, a pointee only an instance decides:
    /// SC404E at an instance where it is zero-sized.
    pub var zst_diff: bool = false
    /// `type_` is a fixed array of known length whose element, or length
    /// parameter, only an instance decides, at `at` its length: SC498E at an
    /// instance where it is larger than the largest object of the target.
    pub var array_size: bool = false
    /// The lane form's call, whose operand rules the instance reruns on the
    /// substituted argument types.
    pub var lane_call: *Expr? = null
    /// An integer `/` or `%` (or its compound form) whose divisor is
    /// `sizeof` of a type only an instance knows, `type_` (`64 / sizeof T`):
    /// a division by zero where that type is zero-sized.
    pub var div: *Expr? = null
    /// A member call on a value nothing types before the instance
    /// (`w.get().m()` on a C++ template over U): SC221E at an instance
    /// whose `m` panics.
    pub var untyped_call: *Expr? = null
    /// A member named through a type parameter nothing binds here (`x->f`
    /// with `x: *T`, T `: type`): the name written, `type_` is the
    /// receiver's type and `use_site` the innermost function or record
    /// around it. An instance whose argument has the member judges its
    /// access from that use site (AccessCheck::check_instance).
    pub var access:   *NamedIdentExpr? = null
    pub var use_site: *Decl?           = null
    /// A field the constructor `unset_ctor` leaves to its default, whose
    /// default only an instance decides (`type_`): SC173E at an instance
    /// where nothing builds that type (CtorInitCheck). `unset_written`:
    /// the constructor does write it, too late to be its initialization.
    pub var unset_field:   *Decl? = null
    pub var unset_ctor:    *Decl? = null
    pub var unset_written: bool   = false
    /// Braces on a generic record, `type_`: checked here against the fields
    /// of one declaration, judged at an instance another one serves (a
    /// specialization declares its own) and for the fields they leave out
    pub var braces: *Expr? = null
    /// Of `braces`: the fields as written, which lowering reorders and
    /// rewrites before a later TU reads this, and the reads of what a
    /// specialization's own fields leave unset.
    pub var given:       FrozenList<InitField>
    pub var unset_reads: FrozenList<SpecUnsetRead>

    pub fn ExtentLiteral(self) { }
}

/// A cast from a mixin base down to the class one of its arguments names,
/// which nothing checks at run time (`&self as *X` in `K<X>`, X `derives
/// K<X>`). CastTyping records each; MixinObjectCheck holds every object the
/// program makes to it.
pub class MixinCast {
    pub var base: *Decl?      = null ///< representative of the source's pattern (`K`).
    pub var arg:  u32         = 0 ///< the argument of `base` that names the target.
    pub var at:   SourceRange = SourceRange::invalid()
    pub var node: u64         = 0 ///< the cast's address: once per cast, and gone with its tree.
    pub var rank: u64         = 0 ///< sema_mint_rank of the group that has it
    pub var from: string ///< the two types, as written there.
    pub var to:   string

    pub fn MixinCast(self) { }
}

/// A place that makes an object with a `K<Q>` in it that no Q contains, for
/// a Q deriving `K<Q>`: an error once the program has a MixinCast from K at
/// that argument. The cast may be in a later file than the place, so a
/// place stays filed: until its tree, or the instance's walk, goes.
pub class MixinSite {
    pub var at:    SourceRange     = SourceRange::invalid()
    pub var node:  u64             = 0 ///< the declaration's or expression's address.
    pub var entry: *InstanceEntry? = null ///< the instance whose body it is in; null for a place outside every generic.
    pub var hint:  string ///< the label at `at`.
    pub var told:  u64             = 0 ///< the `node` of the cast it was reported with; 0 before.
    /// Parallel, one element per such part: its pattern's representative,
    /// the argument that is the class, the message, and the two types.
    pub var bases:  [*Decl]
    pub var args:   [u32]
    pub var msgs:   [string]
    pub var parts:  [string]
    pub var wholes: [string]

    pub fn MixinSite(self) { }
}

/// `read` uses a value `braces` built, before anything sets `field`: a
/// field of a specialization that the braces leave out. Only an instance
/// that specialization serves has the field, so it judges the read (SC179E).
pub struct SpecUnsetRead {
    pub var braces: *Expr?      = null
    pub var field:  *FieldDecl? = null
    pub var read:   *Expr?      = null
}

/// What a member template's body reaches on one receiver
/// (InstanceEntry::on_owners).
pub class OwnerReach {
    /// The instances the receiver's record and its enclosing records are,
    /// innermost first (`Outer<i64>::Gin<i32>`: Gin<i32>, Outer<i64>).
    pub var owners:  [*InstanceEntry]
    pub var reached: [*InstanceEntry] ///< as InstanceEntry::reached, for this receiver only.

    pub fn OwnerReach(self) { }
}

/// A receiver of a member template no check of its body has seen yet
/// (InstantiationRegistry::take_owner_uses).
pub struct OwnerUse {
    pub var entry: *InstanceEntry
    pub var at:    usize          ///< its index in the entry's on_owners.
    pub var site:  SourceRange    ///< the use.
}

/// One concrete instance of a generic type. Both halves of "an
/// instantiation" hang here: the CHECKING-side decl (what RecordType
/// points at, what M2 fills) and the EMIT-side fact (the explicit
/// instantiation directive EmitPlan writes, once, in `home_fid`).
pub class InstanceEntry derives HeapOwner {
    pub var primary:     *Decl?  = null ///< the primary's representative.
    pub var args:        [*Type] ///< canonical, parameter order, packs flat.
    pub var decl:        *Decl?  = null ///< THE instance: explicit spec (representative) or implicit node.
    pub var is_explicit: bool    = false ///< `decl` is user-written.
    pub var home_fid:    u32     = 0 ///< TU that first named it; EmitPlan's home.
    /// The instance of a record whose transfers its pattern leaves to the
    /// instance (ImplicitTransfer::Open) is not COPY to Kairo: MOVE or
    /// NON_TRANSFER. Written by ClassLifecycle::instance_failures; C++'s
    /// own traits would call a `vector<Mv>` field copyable, so the emitter
    /// constrains the copy pair on this answer.
    pub var copy_denied: bool = false
    /// One per `P impl I` bound of the primary, in bound order, then the
    /// rows of each bound interface's `derives` closure: every witness
    /// specialization this instance's body can name (Compiler/Spec/Witnesses.md#emission).
    /// PROGRAM-WIDE (Compiler/Spec/Interfaces.md#program-wide-rows-per-tu-visibility): the union of what every TU that checked
    /// the instance found, each row once, in first-found order: TU (DAG)
    /// order, then bound order, so every TU holding the instance emits the
    /// same rows in the same order (ODR), whichever TU wrote it first or
    /// what that TU imports. Which rows a TU's own Sema may USE is
    /// ConformanceRow::seen_by. Writer: add_rows; `rows_done` says some TU
    /// checked it, so an instance with no bound and one not yet checked are
    /// told apart.
    pub var rows:      [*ConformanceRow]
    pub var rows_done: bool              = false
    /// Its bounds failed where it first became live (reported there, once
    /// per build): a later TU's use reports nothing again (Compiler/Spec/Generics.md#instance-diagnostics).
    pub var failed: bool = false
    /// The partial specialization whose BODY an implicit instance takes, or
    /// null for the primary's. `decl`'s `instantiated_from` stays the
    /// primary either way: every reader of that link asks "which template
    /// is this an instance of" (deduction compares it, is_lang and the
    /// tuple tests key on it), and only the table walks want the body --
    /// they ask Sema's body_of, which reads this.
    pub var pattern: *Decl? = null
    /// Parallel to `pattern`'s generic params: each one's binding for
    /// `args`. `Store<*i32>` against `<P> Store<*P>` is [i32], where `args`
    /// is [*i32]: args are in the PRIMARY's parameter space, so nothing
    /// positional may bind a partial's parameters from them.
    pub var pattern_args: [*Type?]
    /// Two partials both match and neither is more specialized: `pattern`
    /// stays null and these name the first two for Sema's diagnostic,
    /// reported once (`ambiguity_reported`) at a naming site.
    pub var ambiguous_a:        *Decl? = null
    pub var ambiguous_b:        *Decl? = null
    pub var ambiguity_reported: bool   = false
    /// A partial whose pattern matches but whose `requires` clause this
    /// layer could not decide at these arguments (Compiler/Spec/Generics.md#where-groups-on-generic-functions: a `sizeof`
    /// of a record, an `eval` call): it is not selected, and Sema reports
    /// the instance at a naming site, once (`undecided_reported`), rather
    /// than let C++ pick a body Kairo did not type against.
    pub var undecided:          *Decl? = null
    pub var undecided_reported: bool   = false
    /// `undecided`'s clause could not be decided because of a conformance
    /// (a witness this file cannot see), not a value predicate: the note
    /// says so.
    pub var undecided_conformance: bool = false
    /// `undecided`'s clause could not be decided because a `sizeof` or
    /// `alignof` in it names a type whose layout Sema does not know here.
    pub var undecided_measure: bool = false
    /// The selection waits on a conformance conjunct or a size query Sema
    /// has not answered (PartialOracle): `pattern` is not final, and no
    /// reader takes it before SemaContext::settle_entry has run.
    pub var pending: bool = false
    /// The answers given for this instance: node `verdict_at[i]` of partial
    /// `verdict_spec[i]`'s clause is `verdict_v[i]` (a conjunct: 1 holds, 0
    /// does not; a size or alignment: the number; -1 undecidable), assumed
    /// rather than tested when `verdict_early[i]`. Kept across a
    /// re-selection (register_partial), which reads them again.
    pub var verdict_spec:  [*Decl]
    pub var verdict_at:    [*Expr]
    pub var verdict_v:     [i64]
    pub var verdict_early: [bool]
    /// Some answer is still an assumed one: the selection may change when
    /// ConformanceChecking asks again, so it is not reported before.
    pub var provisional: bool = false
    /// A generic ADT's instance: the layout Sema's niche engine predicts C++
    /// picks (an AdtShape as u8: 0 unknown, 1 tagged, 2 niche-filled) and its size in bytes (0
    /// unknown). One writer, EnumLayoutQuery::sweep; InterfaceEmitter pins
    /// both with static_asserts beside the instantiation.
    pub var adt_shape: u8  = 0
    pub var adt_size:  u64 = 0
    /// An ADT instance whose pack elements are tagged by type id (the Panic
    /// lang item, Compiler/Spec/Panic.md#canonical-sets): each element's id, and the 64-bit hash of
    /// its C++ spelling that keys its `__kairo_tid` specialization's guard,
    /// in element order. Empty for every other instance. One writer,
    /// EnumLayoutQuery::sweep; InterfaceEmitter writes the specializations.
    /// Set once, by InstantiationRegistry::set_type_ids.
    pub var type_ids:  FrozenList<u32>
    pub var type_keys: FrozenList<u64>
    /// Each element's Kairo name (`ConfigError`, `i64`), the one the C++
    /// view's `what()` prints (Compiler/Spec/Panic.md#the-c-view): its specialization carries it.
    pub var type_names: FrozenList<string>
    /// Where its payloads start (the union's alignment), 0 unknown.
    pub var payload_offset: u64 = 0
    /// A struct or class instance: its pattern's fields stored in the
    /// zero-sized member wrapper that C++ can name from outside, and each
    /// one's offset Sema predicts at these arguments (parallel). One
    /// writer, EnumLayoutQuery::sweep (set_zst_offsets); InterfaceEmitter
    /// pins each against the backend's beside the instantiation.
    pub var zst_fields:  FrozenList<*FieldDecl>
    pub var zst_offsets: FrozenList<u64>
    /// Where such an instance's set was first formed, and in which TU: the
    /// one place its register-cliff remark (Compiler/Spec/Panic.md#layout) is reported.
    /// One writer, the first former (PanicSets::note_formed).
    pub var formed_at:  SourceRange = SourceRange::invalid()
    pub var formed_fid: u32         = u32::MAX
    /// A generic function's (or a generic record's methods') panic facts at
    /// THIS instance (Compiler/Spec/Panic.md#generic-bodies, Compiler/Spec/Generics.md#decisions: by substitution, never by
    /// re-checking the body): `panic_result` the function's `Panic<T, E...>`
    /// at the arguments, canonical (what the explicit instantiation spells
    /// and the C++ alias must agree with, a static_assert pinning it); and
    /// `panic_types` every dependent panic result its body names (its
    /// FunctionDecl::panic_deps), formed here, which EmitPlan admits so their
    /// elements' `__kairo_tid` specializations are written. `panic_done`
    /// once computed (PanicInstances, Sema's M2 stage, in the first TU after
    /// the entry is live); `panic_checked` once its `try` arms were asked
    /// for duplicates at its arguments (PanicEffectChecking).
    pub var panic_result:  *Type?            = null
    pub var panic_types:   FrozenList<*Type>
    pub var panic_done:    bool              = false
    pub var panic_checked: bool              = false
    /// Its body's deferred f-string holes at THIS instance (FunctionDecl::
    /// fmt_deps substituted, canonical, each once) and, parallel, the name
    /// an address print of each shows (TypeUtil::addr_name): InterfaceEmitter
    /// declares them for the hole's put to read. Computed with the panic
    /// facts, under the same latch.
    pub var fmt_types: FrozenList<*Type>
    pub var fmt_names: FrozenList<string>
    /// Its pattern's list literals over a value-parameter extent were
    /// counted against the extent at its arguments (ArrayIndexCheck).
    pub var extent_checked: bool = false
    /// How many walks of its body MixinObjectCheck has made: one at its own
    /// arguments, then one per element of `on_owners`. u32::MAX for one it
    /// does not walk
    pub var mixin_walks: u32 = 0
    /// Its layout facts (adt_shape, adt_size, type_ids, payload_offset)
    /// are final, or it is no generic ADT's instance: later sweeps skip it.
    pub var layout_swept: bool = false
    /// An argument names a type parameter (`Box<T>` inside a generic body):
    /// a use at no instance of the program, which no sweep acts on. Fixed
    /// at mint: args never change after.
    pub var dep_args: bool = false
    /// Bit `1 << l` while the entry sits in latch `l`'s pending queue
    /// (InstantiationRegistry::pending), so it is queued once. Under the
    /// registry's lock.
    pub var queued: u8 = 0
    /// Its index in the registry's worklist when it was minted. Not kept up
    /// to date (a later mint can sort before it) and read by nothing; the
    /// order itself is `ord_rank` / `ord_seq`.
    pub var seq: u32 = 0
    /// Its worklist key: the import group (rank) whose Sema first
    /// asked for it in the one-thread order, and that group's request count
    /// at the time. The worklist is sorted by it, and `home_fid` is that
    /// request's, so both are what a one-thread run, which mints in exactly
    /// this order, produces, whichever thread asks first
    /// (Compiler/Spec/Generics.md#m1-enumeration).
    pub var ord_rank: u64 = 0
    pub var ord_seq:  u64 = 0
    /// The key of the request behind `formed_fid` (note_formed), the same
    /// rule: the first former in the one-thread order wins.
    pub var formed_rank: u64 = u64::MAX
    pub var formed_seq:  u64 = u64::MAX
    /// For a foreign shell: the rank of the TU whose demand filled it, and
    /// every registry request the fill made (ForeignInstantiate::fill). A
    /// TU earlier in the order that finds it filled re-requests them, as its
    /// own fill would have (rerequest).
    pub var fill_rank: u64 = u64::MAX
    pub var fill_fid:  i64 = -1       ///< the demanding TU it was filled for.
    /// The fill went through the demanding TU's own header set (its `alt`,
    /// the primary's set could not spell an argument), and which set that
    /// was: only a demander with the same set would have filled it alike.
    pub var fill_alt:      unsafe *void     = &null
    pub var fill_used_alt: bool             = false
    pub var fill_reqs:     [*InstanceEntry]
    pub var fill_req_fids: [u32]                    ///< parallel: the fid each request named.
    /// Minted, Live, or Walked (InstLiveness): Walked once its reach has
    /// been walked (ConformanceChecking::discover), every instance its body
    /// reaches in the registry, linked by `reached`, and bound-checked. Only
    /// a Live entry is ever walked.
    pub var liveness: InstLiveness = InstLiveness::Minted
    /// Live: some use needs it. 1 for an instance a tree names at a use
    /// (ConformanceChecking's instantiation site), the reacher's + 1 for one
    /// only a generic body reaches; 0 for an entry nothing has needed yet --
    /// minted by substitution into a losing overload candidate, say, whose
    /// bounds must not be checked (Compiler/Spec/Generics.md#m1-enumeration: depth is a limit, reported).
    pub var depth: u32 = 0
    /// The use site that made its chain's root live, inherited down the
    /// chain: where every diagnostic about this instance is reported (D6),
    /// and the range an instance minted with none of its own takes (D4).
    pub var use_at: SourceRange = SourceRange::invalid()
    /// The live instance whose body made this one live, and the use in that
    /// body (a call, a type) that did: one hop of the instantiation chain
    /// D6's notes print. Null / invalid at a root. Unlike `reached_by` (the
    /// first reacher, for homing) this is the hop that gave it its depth.
    pub var via:    *InstanceEntry? = null
    pub var via_at: SourceRange     = SourceRange::invalid()
    /// The instances its body reaches once its arguments are known
    /// (ConformanceChecking's reach: `outer<M>` calling `inner(Wrap<T>
    /// {...})` reaches `inner<Wrap<M>>` and `Wrap<M>`), in reach order,
    /// deduplicated. None of them is named in any TU's tree, so this edge is
    /// how EmitPlan finds them: every plan holding this instance holds these
    /// too, their explicit instantiation in their home and `extern template`
    /// elsewhere. Writer: add_reach, under the lock.
    pub var reached: [*InstanceEntry]
    /// For a member template of a generic record, whose entry holds the
    /// member's own arguments only (`Box<A>::both<X>` and `Box<B>::both<X>`
    /// are one entry): what its body reaches once a receiver binds the
    /// record's parameters too, one element per receiver instance, in
    /// first-use order. A plan takes an element only when it holds this
    /// entry and every owner: a unit with `Box<B>` alone may be unable to
    /// name A. Writers: add_owner, add_reach, under the lock.
    pub var on_owners: [OwnerReach]
    /// The first instance whose body reached this one, or null (never
    /// reached). The chain diagnostics follow `via` instead: an instance a
    /// tree names is a root whoever reaches it later.
    pub var reached_by: *InstanceEntry? = null
    fn InstanceEntry(self) { }
}

/// A reader's hold on the registry for one scope: `mu` shared, or nothing
/// when `mu` is null (InstantiationRegistry::_read_mutex, while frozen).
class RegistryRead {
    priv var _mu: unsafe *kairo::std::SharedMutex = &null

    fn RegistryRead(self, mu: unsafe *kairo::std::SharedMutex) {
        if mu != &null {
            mu->lock_shared()
        }

        self._mu = mu
    }

    @copy fn RegistryRead(self, const other: Self) = delete

    fn op finally (self) {
        if self._mu != &null {
            self._mu->unlock_shared()
        }
    }
}

pub class InstantiationRegistry {
    /// The build's type store, whose key_args keys an entry as it keys the
    /// record type, so the two agree. Set once, by the table owning both.
    pub var  types:     *CanonicalTypeStore? = null
    priv var _arena:    ArenaAllocator       = ArenaAllocator(256 * 1024)
    priv var _arena_mu: kairo::std::Mutex ///< _arena's, a leaf lock (see the file header).
    /// The destructors of what _arena holds that owns heap memory (every
    /// entry, row and shell, an entry's type_names and fmt_names), run before
    /// the arena goes. shared() under `_arena_mu`, as the arena is.
    priv var _cleanups: ArenaCleanups
    priv var _mu:       kairo::std::SharedMutex
    /// Set by freeze, cleared by thaw: codegen's span, when every mint is
    /// done. Readers skip `_mu` then (a shared lock takes libc++'s inner
    /// mutex, and codegen's plans read per admitted instance on every
    /// worker), and a writer is an ICE instead of a race.
    /// Relaxed on both sides: the driver stores it before it submits the
    /// span's first pool task and clears it after waiting for the last, and
    /// the pool's queue and wait_group already order those stores against
    /// every task's loads, so a read needs no acquire of its own.
    priv var _frozen: kairo::std::Atomic<bool> = kairo::std::Atomic<bool>(false)
    /// bucket hash -> entries. Every hit is confirmed by a structural compare.
    /// Keys are _hash's, which keeps clear of DenseMap's reserved values.
    /// Its order means nothing (hashes of pointers), so nothing iterates
    /// it for output: collect() reads _order instead.
    priv var _table: llvm::DenseMap<u64, [*InstanceEntry]>
    /// primary -> its partial specializations, in registration order. The
    /// lists live in _partials_arena: partials_of() hands one out, and a
    /// DenseMap rehash would move it.
    priv var _partials:       llvm::DenseMap<u64, unsafe *[*Decl]>
    priv var _partials_arena: llvm::SpecificBumpPtrAllocator<[*Decl]>
    /// A generic function's full specializations written in another module
    /// than the primary (RedeclMerge::_pair_spec), keyed by the primary's
    /// representative. One written beside its primary is found in the
    /// primary's scope and is not here. Same lifetime rule as _partials.
    priv var _fn_specs:       llvm::DenseMap<u64, unsafe *[*Decl]>
    priv var _fn_specs_arena: llvm::SpecificBumpPtrAllocator<[*Decl]>
    /// primary -> the entries of its explicit specializations, in the order
    /// they were made (specs_of). Same lifetime rule as _partials.
    priv var _explicit:       llvm::DenseMap<u64, unsafe *[*InstanceEntry]>
    priv var _explicit_arena: llvm::SpecificBumpPtrAllocator<[*InstanceEntry]>
    /// implicit node -> the entry it was minted for. An implicit node's own
    /// `spec_args` stay EMPTY (they are the user-written `<...>` of an
    /// explicit spec, and every printer reads them that way), so this is how
    /// a holder of the node alone gets back its args.
    priv var _by_node: llvm::DenseMap<u64, *InstanceEntry>
    /// The conformance table: hash of (conformer, interface) -> rows. Same
    /// arena and lock as the instances; rows are immutable once added.
    priv var _rows: llvm::DenseMap<u64, [*ConformanceRow]>
    /// The same rows keyed by their conformer alone (canonical, unqualified):
    /// a reader that knows the interface by its DECL, not its type, finds
    /// them here (rows_of: EmitPlan's std::hash adapter, which has the Hash
    /// lang item's decl but no canonical interface type to probe with).
    priv var _rows_by_conformer: llvm::DenseMap<u64, [*ConformanceRow]>
    /// DECLARED rows (`class X impl I`, `extend X impl I`), keyed by the
    /// declaring decl's address: the rows EmitPlan admits where that decl is
    /// emitted, with no Kairo instance to reach them (Compiler/Spec/Witnesses.md#emission). A
    /// row here is also in `_rows` (the same identity a use finds), since
    /// `ConformanceRow::declared` is first-writer and a use may build the
    /// row before the declaration is checked.
    priv var _declared: llvm::DenseMap<u64, [*ConformanceRow]>
    /// THE worklist (Compiler/Spec/Generics.md#m1-enumeration): every entry, in mint order. Every mint (
    /// T and X naming one, Deduction::substitute, ConformanceChecking's
    /// reach, the lang records, CallLowering's thunks, foreign) goes
    /// through _new_entry, which appends here, so nothing can mint around
    /// it. collect() reads this, never the hash table: anything that
    /// iterates the registry gets the same order on every run.
    priv var _order: [*InstanceEntry]
    /// The generics a `void` argument reaches, with the argument's index
    /// (void_uses), each once: noted by the mint, and by note_void_args for
    /// a call that has no instance.
    priv var _void_seen: llvm::DenseSet<u64>
    priv var _void_of:   [*Decl]
    priv var _void_at:   [u32]
    /// The entries drop_entries took out and sweep_dead has not cleared
    /// yet: a live check's, between a retraction and the moment the
    /// replaced trees are freed.
    priv var _dropped: [*InstanceEntry]
    /// The rows sweep_dead took out of the tables and has not cleared yet.
    priv var _dead_rows: [*ConformanceRow]
    /// What add_owner recorded and take_owner_uses has not handed out.
    priv var _owner_uses: [OwnerUse]
    /// The ExtentLiterals of each generic, by its representative's address,
    /// in record order
    priv var _extent_lits: llvm::DenseMap<u64, [ExtentLiteral]>
    /// Every MixinCast, and every MixinSite not reported.
    priv var _mixin_casts: [MixinCast]
    priv var _mixin_sites: [MixinSite]
    /// The smallest rank note_mixin was called at, u64::MAX before
    priv var _mixin_rank: u64 = u64::MAX
    /// The SiteGuards of each site, by its node's address, outermost first.
    priv var _site_guards: llvm::DenseMap<u64, [SiteGuard]>
    /// The SureSites of each generic function that has one, by its
    /// representative's address, in the order they run.
    priv var _sure_sites: llvm::DenseMap<u64, [SureSite]>
    /// Per InstanceLatch (indexed by its value), the entries its sweep may
    /// still act on, by their primary's address: what pending() hands out.
    /// The three live-entry sweeps' are queued by mark_live, LayoutSwept's
    /// by the mint and by mark_live; an entry leaves at the first pending()
    /// after its latch is taken. Ambiguity's and Undecided's stay empty
    /// (claimed at naming sites, not swept).
    priv var _pend: [llvm::DenseMap<u64, [*InstanceEntry]>; 6]
    /// fid -> the entries note_formed gave that fid, in call order. A later
    /// note_formed can move an entry to another fid: readers check
    /// `formed_fid` again.
    priv var _formed_in: llvm::DenseMap<u64, [*InstanceEntry]>
    /// When set (FrontendAction::refresh), every mark_live of an entry
    /// that is already live is recorded here with the use that asked: in a
    /// fresh run the FIRST use in the one-thread order owns the entry's
    /// reports, and a re-check has to know when it added an earlier one.
    pub var relive_log: unsafe *[*InstanceEntry] = &null
    pub var relive_at:  unsafe *[SourceRange]    = &null
    /// The key of a request made outside any group's Sema (header indexing
    /// before Sema: rank 0; codegen after it: the driver raises the floor),
    /// which keeps such mints in time order around Sema's.
    priv var _floor_rank: u64 = 0
    priv var _floor_seq:  u64 = 0
    priv var _ranks_used: u64 = 0 ///< reserve_ranks

    fn InstantiationRegistry(self) {
        self._arena.shared(unsafe &self._arena_mu)
        self._cleanups.shared(unsafe &self._arena_mu)
        self._table.reserve(128)
    }

    /// # Read-only span

    /// Read-only until thaw: the caller has finished every mint and every
    /// other write for now, and submits no pool task that reads before this.
    pub fn freeze(self) {
        self._frozen.store(true, kairo::std::MemoryOrder::relaxed)
    }

    /// Writable again: the caller has waited for every task that read
    /// during the span.
    pub fn thaw(self) {
        self._frozen.store(false, kairo::std::MemoryOrder::relaxed)
    }

    priv fn _frozen_now(self) -> bool {
        return self._frozen.load(kairo::std::MemoryOrder::relaxed)
    }

    /// What every reader locks: `_mu`, or null while frozen.
    priv fn _read_mutex(self) -> unsafe *kairo::std::SharedMutex {
        if self._frozen_now() {
            return &null
        }

        return unsafe &self._mu
    }

    /// A writer called between freeze and thaw: its readers hold no lock,
    /// so going on would race them.
    priv fn _frozen_write(self, const writer: string) {
        kairo::std::ice_fail(
            "InstantiationRegistry::" + writer + " called while the registry is frozen for codegen",
        )
    }

    /// Entries are never destroyed before this (drop_entries leaves them
    /// allocated), so what they own dies here or never.
    fn op finally (self) {
        self._cleanups.run()
    }

    /// # Lookup / create

    /// The entry for (primary, args), or null if none was ever named.
    pub fn find(self, primary: *Decl?, args_in: unsafe *[*Type]) -> *InstanceEntry? {
        var        dd:   [*Type]
        var unsafe *args         = self._set_args(primary, args_in, unsafe &dd)
        var        rlock         = RegistryRead(self._read_mutex())
        return self._probe(self._hash(primary, args), primary, *args)
    }

    /// The entry an IMPLICIT node was minted for, or null (an explicit spec,
    /// or not a registry node at all).
    pub fn entry_of(self, node: *Decl?) -> *InstanceEntry? {
        var rlock = RegistryRead(self._read_mutex())
        return self._entry_of_locked(node)
    }

    /// entry_of's lookup. Caller holds the lock (either mode).
    priv fn _entry_of_locked(self, node: *Decl?) -> *InstanceEntry? {
        var it = self._by_node.find((if (node != null) => (unwrap!(node) as usize) else => (0 as usize)) as u64)
        if it == self._by_node.end() {
            return &null
        }

        return it->second
    }

    /// The partial an IMPLICIT node's body comes from (InstanceEntry::pattern),
    /// null for the primary's or a non-registry node; its parameters'
    /// bindings are appended to `out` when it is non-null. Read under the
    /// lock: register_partial re-selects an entry (clears and refills both)
    /// under the write lock while kals workers read them.
    ///
    /// `waits`, when given, is told whether the selection still waits on
    /// Sema (InstanceEntry::pending); a waiting one answers null here.
    pub fn pattern_of(self, node: *Decl?, out: *[*Type?]?, waits: *bool? = null) -> *Decl? {
        var rlock = RegistryRead(self._read_mutex())
        var *e?   = self._entry_of_locked(node)
        if waits != &null {
            *waits = e != &null && e->pending
            if *waits {
                return &null
            }
        }

        if e == &null || e->pattern == &null {
            return &null
        }

        if out != &null {
            for var i: usize = 0; i < e->pattern_args.size(); ++i {
                out->push(e->pattern_args[i])
            }
        }

        return e->pattern
    }

    /// Get-or-create. On create, mints the implicit instantiation node.
    /// `ctx` is the PRIMARY's context (NameLookup::ctx_of(primary)): the
    /// node's names are the primary's names, interned in the primary's TU.
    /// PRE: every arg canonical and non-dependent. Callers that cannot
    /// promise that (T on a dependent use) must not call this.
    pub fn instance_for(self,
                        primary: *Decl?,
                        args_in: unsafe *[*Type],
                        fid:     u32,
                        ctx:     *ASTContext?) -> *InstanceEntry? {
        if self._frozen_now() {
            self._frozen_write("instance_for")
        }

        if primary == &null || args_in == &null || ctx == &null {
            return &null
        }

        // Every REQUEST reads the pattern's body, not only the one that
        // mints: an instance is checked once, by its first namer, and a later
        // namer in another file depends on that body all the same.
        var unsafe *deps = dep_log_current()
        if deps != &null {
            deps->body(primary as usize as u64)
        }

        var        dd:   [*Type]
        var unsafe *args         = self._set_args(primary, args_in, unsafe &dd)
        var        h             = self._hash(primary, args)

        var lock     = kairo::std::LockGuard(self._mu)
        var kr:  u64 = 0
        var ks:  u64 = 0
        self._mint_key(&kr, &ks)
        var *hit? = self._probe(h, primary, *args)
        if hit != &null {
            self._claim(hit, kr, ks, fid)
            return hit
        }

        var *node? = self._new_instance(primary, ctx)
        if node == &null {
            return &null
        }

        var *e = self._new_entry(primary, *args, node, false, fid, kr, ks)

        var bucket: *[*InstanceEntry] = &self._table[h]
        push_small(bucket, e)
        self._by_node[node as usize as u64] = e
        self._select_into(e)
        return e
    }

    /// Record a user-written EXPLICIT full specialization. Returns the entry
    /// for its args, which the caller inspects:
    ///   entry->decl == spec          fresh; nothing else to do.
    ///   entry->is_explicit, != spec  a second explicit spec for the same
    ///                                args: a redecl chain (fwd + def) or a
    ///                                redefinition. T links and judges.
    ///   !entry->is_explicit          an implicit node already exists: some
    ///                                use named these args before the spec
    ///                                was seen. T diagnoses.
    pub fn register_explicit(self,
                             primary: *Decl?,
                             args_in: unsafe *[*Type],
                             spec:    *Decl?,
                             fid:     u32) -> *InstanceEntry? {
        if self._frozen_now() {
            self._frozen_write("register_explicit")
        }

        if primary == &null || args_in == &null || spec == &null {
            return &null
        }

        var        dd:   [*Type]
        var unsafe *args         = self._set_args(primary, args_in, unsafe &dd)
        var        h             = self._hash(primary, args)

        var lock     = kairo::std::LockGuard(self._mu)
        var kr:  u64 = 0
        var ks:  u64 = 0
        self._mint_key(&kr, &ks)
        var *hit? = self._probe(h, primary, *args)
        if hit != &null {
            self._claim(hit, kr, ks, fid)
            return hit
        }

        var *e = self._new_entry(primary, *args, spec, true, fid, kr, ks)
        var bucket: *[*InstanceEntry] = &self._table[h]
        push_small(bucket, e)
        return e
    }

    /// After T links a fwd-declared spec to its definition the representative
    /// changes; the entry must point at it BEFORE any RecordType is minted.
    pub fn retarget(self, e: *InstanceEntry?, rep: *Decl?) {
        if self._frozen_now() {
            self._frozen_write("retarget")
        }

        if e == &null || rep == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        e->decl = rep
    }

    /// # Partial specializations

    /// `spec` is a REPRESENTATIVE: its parameters' GenericParamType owner
    /// is that decl, and matching binds by owner identity. Entries already
    /// minted for `primary` are re-selected: T registers a TU's specs before
    /// it resolves anything else in it, so a re-selection here only ever
    /// moves an instance no body has been typed against yet.
    pub fn register_partial(self, primary: *Decl?, spec: *Decl?) {
        if self._frozen_now() {
            self._frozen_write("register_partial")
        }

        if primary == &null || spec == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        // before any instance is selected: T registers a TU's specs first
        decl_set_has_partials(representative(primary))
        var unsafe **slot = unsafe &self._partials[primary as usize as u64]
        if *slot == &null {
            var unsafe *v = self._partials_arena.Allocate(1)
            __builtin_construct_at<[*Decl]>(unsafe (v as unsafe *u8))

            *slot = v
        }

        (*slot)->push(spec)
        for var it = self._table.begin(); it != self._table.end(); ++it {
            for var i: usize = 0; i < it->second.size(); ++i {
                var *e = it->second[i]
                if e->primary == primary && !e->is_explicit {
                    self._select_into(e)
                }
            }
        }
    }

    /// # Function specializations in another module

    /// `spec` specializes `primary` (a representative) from a module other
    /// than the primary's. Idempotent.
    pub fn register_fn_spec(self, primary: *Decl?, spec: *Decl?) {
        if self._frozen_now() {
            self._frozen_write("register_fn_spec")
        }

        if primary == &null || spec == &null {
            return
        }

        var        lock   = kairo::std::LockGuard(self._mu)
        var unsafe **slot = unsafe &self._fn_specs[primary as usize as u64]
        if *slot == &null {
            var unsafe *v = self._fn_specs_arena.Allocate(1)
            __builtin_construct_at<[*Decl]>(unsafe (v as unsafe *u8))

            *slot = v
        }

        for var i: usize = 0; i < (*slot)->size(); ++i {
            if (**slot)[i] == spec {
                return
            }
        }

        (*slot)->push(spec)
    }

    /// Every specialization register_fn_spec recorded for `primary`, in
    /// registration order, appended to `out`.
    pub fn fn_specs_of(self, primary: *Decl?, out: *[*Decl]) {
        if primary == &null || is_null_addr(out) {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var it    = self._fn_specs.find(primary as usize as u64)
        if it == self._fn_specs.end() {
            return
        }

        for var i: usize = 0; i < it->second->size(); ++i {
            out->push((*it->second)[i])
        }
    }

    /// Every primary register_fn_spec holds a specialization of, appended to
    /// `out` in the table's order, which follows addresses: a caller sorts
    /// what it reports.
    pub fn fn_spec_primaries(self, out: *[*Decl]) {
        var rlock = RegistryRead(self._read_mutex())
        for var it = self._fn_specs.begin(); it != self._fn_specs.end(); ++it {
            if it->second->size() > 0 {
                out->push(
                    unsafe ((it->first as usize as unsafe *Decl) as *Decl),
                )
            }
        }
    }

    /// # List literals over a value-parameter extent

    pub fn add_extent_literal(self, x: ExtentLiteral) {
        if self._frozen_now() {
            self._frozen_write("add_extent_literal")
        }

        if x.owner == &null || x.type_ == &null && x.untyped_call == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._extent_lits[unwrap!(x.owner) as usize as u64].push(x)
    }

    /// The ExtentLiterals of generic `owner`, in record order, appended to
    /// `out`
    pub fn extent_literals(self, owner: *Decl?, out: *[ExtentLiteral]) {
        if owner == &null {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var it    = self._extent_lits.find(unwrap!(owner) as usize as u64)
        if it == self._extent_lits.end() {
            return
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            out->push(it->second[i])
        }
    }

    /// Every generic with an ExtentLiteral, appended to `out` in no order a
    /// report may follow
    pub fn extent_owners(self, out: *[*Decl]) {
        var rlock = RegistryRead(self._read_mutex())
        for var it = self._extent_lits.begin(); it != self._extent_lits.end(); ++it {
            out->push(unsafe ((it->first as usize as unsafe *Decl) as *Decl))
        }
    }

    pub fn add_mixin_cast(self, x: MixinCast) {
        if self._frozen_now() {
            self._frozen_write("add_mixin_cast")
        }

        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < self._mixin_casts.size(); ++i {
            if self._mixin_casts[i].node == x.node {
                return
            }
        }

        self._mixin_casts.push(x)
        self._mixin_casts[self._mixin_casts.size() - 1].rank = *sema_mint_rank()
        self._note_mixin()
    }

    /// The calling thread's group has a class or a cast without which the
    /// program has no MixinSite to report
    pub fn note_mixin(self) {
        if self._frozen_now() {
            self._frozen_write("note_mixin")
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._note_mixin()
    }

    /// Under the lock
    priv fn _note_mixin(self) {
        if *sema_mint_rank() < self._mixin_rank {
            self._mixin_rank = *sema_mint_rank()
        }
    }

    /// note_mixin was called in the calling thread's group or an earlier
    /// one. A later one's front may have called it too, and does not count:
    /// the answer is the one-thread run's
    pub fn has_mixins(self) -> bool {
        var rlock = RegistryRead(self._read_mutex())
        return self._mixin_rank <= *sema_mint_rank()
    }

    /// The MixinCast from `base` at argument `arg` that comes first in the
    /// sources, into `out`; false when there is none. Not the first
    /// recorded, and none of a later group than the caller's: the fronts
    /// that record them run side by side
    pub fn mixin_cast_of(self, base: *Decl, arg: u32, out: *MixinCast) -> bool {
        var rlock = RegistryRead(self._read_mutex())
        var found = false
        for var i: usize = 0; i < self._mixin_casts.size(); ++i {
            var *c = &self._mixin_casts[i]
            if c->base != base
                || c->arg != arg
                || c->rank > *sema_mint_rank()
                || found && out->at.start.raw() <= c->at.start.raw() {
                continue
            }

            found     = true
            out->base = c->base
            out->arg  = c->arg
            out->at   = c->at
            out->node = c->node
            out->rank = c->rank
            out->from = c->from.copy()
            out->to   = c->to.copy()
        }

        return found
    }

    pub fn add_mixin_site(self, x: MixinSite) {
        if self._frozen_now() {
            self._frozen_write("add_mixin_site")
        }

        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < self._mixin_sites.size(); ++i {
            if self._mixin_sites[i].node == x.node && self._mixin_sites[i].entry == x.entry {
                return
            }
        }

        self._mixin_sites.push(x)
    }

    /// The places of a take_mixin_sites, filed again.
    pub fn put_mixin_sites(self, l: [MixinSite]) {
        if self._frozen_now() {
            self._frozen_write("put_mixin_sites")
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._mixin_sites = l
    }

    /// Every MixinSite, in the order they were filed; none stays here. The
    /// one caller, on the driver thread, puts them back (put_mixin_sites).
    pub fn take_mixin_sites(self) -> [MixinSite] {
        if self._frozen_now() {
            self._frozen_write("take_mixin_sites")
        }

        var lock = kairo::std::LockGuard(self._mu)
        var out  = std::move(self._mixin_sites)
        self._mixin_sites = []
        return out
    }

    pub fn add_site_guard(self, site: u64, g: SiteGuard) {
        if self._frozen_now() {
            self._frozen_write("add_site_guard")
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._site_guards[site].push(g)
    }

    pub fn set_sure_sites(self, fn_: *Decl, sites: [SureSite]) {
        if self._frozen_now() {
            self._frozen_write("set_sure_sites")
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._sure_sites[fn_ as usize as u64] = sites
    }

    pub fn has_sure_sites(self, fn_: *Decl?) -> bool {
        var rlock = RegistryRead(self._read_mutex())
        return fn_ != &null && self._sure_sites.contains(unwrap!(fn_) as usize as u64)
    }

    /// The SureSites of generic function `fn_`, appended to `out`.
    pub fn sure_sites(self, fn_: *Decl, out: *[SureSite]) {
        var rlock = RegistryRead(self._read_mutex())
        var it    = self._sure_sites.find(fn_ as usize as u64)
        if it == self._sure_sites.end() {
            return
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            out->push(it->second[i].copy())
        }
    }

    /// Every generic function with a SureSite, appended to `out`.
    pub fn sure_owners(self, out: *[*Decl]) {
        var rlock = RegistryRead(self._read_mutex())
        for var it = self._sure_sites.begin(); it != self._sure_sites.end(); ++it {
            out->push(unsafe ((it->first as usize as unsafe *Decl) as *Decl))
        }
    }

    /// Every SiteGuard of `site`, outermost first, appended to `out`.
    pub fn site_guards(self, site: u64, out: *[SiteGuard]) {
        var rlock = RegistryRead(self._read_mutex())
        var it    = self._site_guards.find(site)
        if it == self._site_guards.end() {
            return
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            out->push(it->second[i])
        }
    }

    pub fn partials_of(self, primary: *Decl) -> unsafe *[*Decl] {
        var rlock = RegistryRead(self._read_mutex())
        var it    = self._partials.find(primary as usize as u64)
        if it == self._partials.end() {
            return &null
        }

        return it->second
    }

    /// Every user-written specialization of `primary`, partial and
    /// explicit, appended to `out`: partials in registration order, then
    /// the explicit ones in the order their entries were made.
    /// EmitPlan declares them wherever it declares the primary. A TU that
    /// sees `Store` but not `Store<bool>` would instantiate the primary for
    /// it, an ODR violation no linker reports.
    pub fn specs_of(self, primary: *Decl?, out: *[*Decl]) {
        if primary == &null || is_null_addr(out) {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var it    = self._partials.find(primary as usize as u64)
        if it != self._partials.end() {
            for var i: usize = 0; i < it->second->size(); ++i {
                out->push((*it->second)[i])
            }
        }

        var ex = self._explicit.find(primary as usize as u64)
        if ex != self._explicit.end() {
            for var i: usize = 0; i < ex->second->size(); ++i {
                out->push(unwrap!((*ex->second)[i]->decl))
            }
        }
    }

    /// Every explicit specialization entry of `primary`, in the order the
    /// entries were made, appended to `out`.
    pub fn explicits_of(self, primary: *Decl?, out: *[*InstanceEntry]) {
        if primary == &null {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var ex    = self._explicit.find(primary as usize as u64)
        if ex != self._explicit.end() {
            for var i: usize = 0; i < ex->second->size(); ++i {
                out->push((*ex->second)[i])
            }
        }
    }

    /// The partial specialization of `primary` that `args` select, with
    /// its parameters' bindings in `out_args`; null for the primary (none
    /// matched, or an ambiguity: the instance path reports that one).
    /// For a DEPENDENT use (`Store<*P>` as an extension's receiver, a
    /// partial's own Self), which has no entry to cache on: the args'
    /// parameters are opaque here, so `*P` selects `<Q> Store<*Q>` with
    /// Q := P, and a bare `T` selects nothing.
    pub fn select_partial(self, primary: *Decl?, args: *[*Type], out_args: *[*Type?]) -> *Decl? {
        if primary == &null || is_null_addr(args) {
            return &null
        }

        var rlock = RegistryRead(self._read_mutex())
        var sel   = PartialSelection()
        return self._select(primary, args, out_args, &sel)
    }

    /// select_partial for the arguments a dependent use `r` of a primary is
    /// written with. Null too for an instance, whose entry keeps its
    /// selection, and for a specialization's own type.
    pub fn partial_of_use(self, r: *RecordType, out_args: *[*Type?]) -> *Decl? {
        var *d? = r->decl
        if d == &null
            || r->args.size() == 0
            || decl_is_instance(d)
            || decl_spec_kind(d) == SpecKind::Explicit
            || decl_spec_kind(d) == SpecKind::Partial {
            return &null
        }

        var args: [*Type]
        for var i: usize = 0; i < r->args.size(); ++i {
            args.push(r->args[i])
        }

        return self.select_partial(representative(d), &args, out_args)
    }

    /// # Conformance conjuncts (PartialOracle)

    /// `e`'s selection waits on a conformance conjunct.
    pub fn selection_pending(self, e: *InstanceEntry?) -> bool {
        if e == &null {
            return false
        }

        var rlock = RegistryRead(self._read_mutex())
        return e->pending
    }

    /// The conformance conjuncts `e`'s selection waits on, appended to
    /// `out`: those the clauses of the partials whose pattern matches
    /// reach with what is answered so far. A conjunct behind an
    /// unanswered one (`A impl I && B impl J`) is reached, and listed,
    /// once that one is answered.
    pub fn questions(self, e: *InstanceEntry?, out: *PartialQuestions) {
        if e == &null {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        if !e->pending {
            return
        }

        var sel = PartialSelection()
        sel.entry = e
        sel.ask   = out
        var binds: [*Type?]
        self._select(e->primary, &e->args, &binds, &sel)
    }

    /// Every conjunct answered for `e` so far, each with the bindings it
    /// was asked at, appended to `out`. One whose partial is gone (a
    /// retracted file's) or does not match is left out.
    pub fn answered(self, e: *InstanceEntry?, out: *PartialQuestions) {
        if e == &null {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var it = self._partials.find((if (e->primary != null) => (unwrap!(e->primary) as usize) else => (0 as usize)) as u64)
        if it == self._partials.end() {
            return
        }

        var unsafe *ps = it->second
        for var i: usize = 0; i < e->verdict_at.size(); ++i {
            var known = false
            for var k: usize = 0; k < ps->size(); ++k {
                if (*ps)[k] == e->verdict_spec[i] {
                    known = true
                    break
                }
            }

            var binds: [*Type?]
            if !known || !self._matches(e->verdict_spec[i], e->args, &binds) {
                continue
            }

            out->add(e->verdict_spec[i], e->verdict_at[i], binds)
            out->v[out->v.size() - 1]         = e->verdict_v[i]
            out->early[out->early.size() - 1] = e->verdict_early[i]
        }
    }

    /// Sema's answers `qs` for `e`, then its selection again with them. An
    /// answer the entry already holds stays (another file's got there
    /// first, and one instance has one body) unless `replace`:
    /// ConformanceChecking's second ask of an assumed answer.
    pub fn settle(self, e_in: *InstanceEntry?, qs: *PartialQuestions, replace: bool) {
        if self._frozen_now() {
            self._frozen_write("settle")
        }

        if e_in == &null {
            return
        }

        var *e   = unwrap!(e_in)
        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < qs->at.size(); ++i {
            var at: usize = usize::MAX
            for var k: usize = 0; k < e->verdict_at.size(); ++k {
                if e->verdict_at[k] == qs->at[i] {
                    at = k
                    break
                }
            }

            if at == usize::MAX {
                e->verdict_spec.push(qs->spec[i])
                e->verdict_at.push(qs->at[i])
                e->verdict_v.push(qs->v[i])
                e->verdict_early.push(qs->early[i])
                continue
            }

            if replace {
                e->verdict_v[at]     = qs->v[i]
                e->verdict_early[at] = qs->early[i]
            }
        }

        self._select_into(e)
    }

    /// ## matching (under the lock; pure: reads canonical types only)

    /// C++ partial-specialization selection, simplified: every partial whose
    /// pattern matches `args`, then the one strictly more specialized than
    /// each other match ([temp.class.order]); two with no order between them
    /// are ambiguous, reported through `sel` with the rest. An IMPORTED
    /// primary's instances are clang's to fill, partial included
    /// (ForeignInstantiate), so it never selects here.
    priv fn _select(self,
                    primary:  *Decl?,
                    args:     *[*Type],
                    out_args: *[*Type?],
                    sel:      *PartialSelection) -> *Decl? {
        if decl_is_imported(primary) {
            return &null
        }

        var it = self._partials.find((if (primary != null) => (unwrap!(primary) as usize) else => (0 as usize)) as u64)
        if it == self._partials.end() {
            return &null
        }

        var unsafe *ps = it->second

        // A partial's own Self, named inside its body: that partial. Its
        // clause is the body's premise, so it is not asked, and no other
        // partial's clause is asked of its parameters (two bounded
        // partials with one pattern must not make each other's Self
        // ambiguous).
        if self._any_dependent(*args) {
            for var i: usize = 0; i < ps->size(); ++i {
                var own: [*Type?]
                if self._matches((*ps)[i], *args, &own) && self._own_binds((*ps)[i], own) {
                    if !is_null_addr(out_args) {
                        out_args->clear()
                        self._matches((*ps)[i], *args, out_args)
                    }

                    return (*ps)[i]
                }
            }
        }

        var hits: [*Decl]
        for var i: usize = 0; i < ps->size(); ++i {
            var binds: [*Type?]
            if !self._matches((*ps)[i], *args, &binds) {
                continue
            }

            // A `requires`-selected partial (Compiler/Spec/Generics.md#where-groups-on-generic-functions) also needs its
            // clause to hold at the bindings: C++ evaluates the same clause,
            // which the emitted partial carries, so both pick alike.
            var cx = PartialPredCtx()
            cx.entry = sel->entry
            var h = self.requires_holds((*ps)[i], &binds, &cx)
            if h < 0 && cx.open.size() > 0 {
                // Sema's to answer: neither selected nor undecided yet.
                sel->pending = true
                var *ask? = sel->ask
                if ask != &null {
                    for var k: usize = 0; k < cx.open.size(); ++k {
                        ask->add((*ps)[i], cx.open[k], binds)
                    }
                }

                continue
            }

            if h == 0 {
                continue
            }

            if h < 0 {
                if sel->undecided == &null {
                    sel->undecided   = (*ps)[i]
                    sel->conformance = cx.conformance
                    sel->measured    = cx.measured
                }

                continue
            }

            hits.push((*ps)[i])
        }

        if hits.size() == 0 {
            return &null
        }

        var best: *Decl? = null
        for var i: usize = 0; i < hits.size(); ++i {
            var wins = true
            for var j: usize = 0; j < hits.size(); ++j {
                if i == j {
                    continue
                }

                if !self._more_specialized(hits[i], hits[j]) {
                    wins = false
                    break
                }
            }

            if wins {
                best = hits[i]
                break
            }
        }

        if best == &null {
            sel->amb_a = hits[0]
            sel->amb_b = hits[1]
            return &null
        }

        if !is_null_addr(out_args) {
            out_args->clear()
            self._matches(best, *args, out_args)
        }

        return best
    }

    /// Under the write lock. Idempotent: a re-selection (register_partial,
    /// settle) overwrites every field it owns. The conformance answers are
    /// not among them: they are read here.
    priv fn _select_into(self, e: *InstanceEntry) {
        e->pattern = &null
        e->pattern_args.clear()
        e->ambiguous_a           = &null
        e->ambiguous_b           = &null
        e->undecided             = &null
        e->undecided_conformance = false
        e->undecided_measure     = false
        var sel = PartialSelection()
        sel.entry  = e
        e->pattern = self._select(e->primary, &e->args, &e->pattern_args, &sel)

        e->ambiguous_a = sel.amb_a
        e->ambiguous_b = sel.amb_b
        e->pending     = sel.pending
        e->provisional = false
        for var i: usize = 0; i < e->verdict_early.size(); ++i {
            if e->verdict_early[i] {
                e->provisional = true
            }
        }

        // A dependent instance decides nothing; only a concrete one is
        // reported.
        if !self._any_dependent(e->args) {
            e->undecided             = sel.undecided
            e->undecided_conformance = sel.conformance
            e->undecided_measure     = sel.measured
        }
    }

    /// `spec`'s pattern against `args`. `binds` gets `spec`'s parameters'
    /// bindings, laid out as an instance's arguments are for its primary
    /// (InstanceEntry::args): one type per parameter, and a type pack, the
    /// last parameter (TypeResolve refuses a partial whose pack is not),
    /// as its elements, none for an empty pack. Every parameter is bound
    /// or the match fails (one the pattern never names cannot be deduced,
    /// which C++ rejects at the declaration).
    priv fn _matches(self, spec: *Decl, const args: [*Type], binds: *[*Type?]) -> bool {
        var pat           = decl_spec_args(spec)
        var pats: [*Type]
        for var i: usize = 0; i < pat.size(); ++i {
            var *p = pat[i]
            if is_null_addr(p) || p->canonical == &null {
                return false
            }

            pats.push(unwrap!(p->canonical))
        }

        var gps = decl_generic_params(spec)
        var m   = PartialMatch()
        for var i: usize = 0; i < gps.size(); ++i {
            m.one.push(&null)
        }

        if !self._match_seq(pats, args, spec, &m) {
            return false
        }

        binds->clear()
        for var i: usize = 0; i < gps.size(); ++i {
            if !is_null_addr(gps[i]) && gps[i]->is_pack {
                if i + 1 != gps.size() || !m.pack_bound {
                    return false
                }

                for var k: usize = 0; k < m.pack.size(); ++k {
                    binds->push(m.pack[k])
                }

                break
            }

            if m.one[i] == &null {
                return false
            }

            binds->push(m.one[i])
        }

        return true
    }

    /// The generic parameters of partial `spec` its pattern `pats` (canonical,
    /// in order) never binds, by index into `out`. The pattern is matched
    /// against itself, so every parameter it names where _match reads binds
    /// to itself; one left unbound binds against no argument list, and
    /// _matches never selects the partial. False, `out` untouched, when the
    /// matcher cannot take the pattern apart: it says nothing then.
    pub fn unbound_params(self, spec: *Decl, const pats: [*Type], out: *[usize]) -> bool {
        var gps = decl_generic_params(spec)
        var m   = PartialMatch()
        for var i: usize = 0; i < gps.size(); ++i {
            m.one.push(&null)
        }

        if !self._match_seq(pats, pats, spec, &m) {
            return false
        }

        for var i: usize = 0; i < gps.size(); ++i {
            if is_null_addr(gps[i]) {
                continue
            }

            if (gps[i]->is_pack && !m.pack_bound) || (!gps[i]->is_pack && m.one[i] == &null) {
                out->push(i)
            }
        }

        return true
    }

    /// The argument list `args` against the pattern list `pats` (a
    /// partial's own, or a record's inside it). A list that ends in an
    /// expansion of `spec`'s pack (`X<A, Rest...>`) matches its leading
    /// patterns one to one and gives the pack every argument left, none
    /// included; a second expansion of the pack must meet the same
    /// elements. Any other list matches one to one.
    priv fn _match_seq(self,
                       const pats: [*Type],
                       const args: [*Type],
                       spec:       *Decl,
                       m:          *PartialMatch) -> bool {
        var n = pats.size()
        if n == 0 || !self._own_pack(pats[n - 1], spec) {
            if n != args.size() {
                return false
            }

            for var i: usize = 0; i < n; ++i {
                if !self._match(pats[i], args[i], spec, m) {
                    return false
                }
            }

            return true
        }

        var lead = n - 1
        if args.size() < lead {
            return false
        }

        for var i: usize = 0; i < lead; ++i {
            if !self._match(pats[i], args[i], spec, m) {
                return false
            }
        }

        if !m->pack_bound {
            m->pack_bound = true
            for var i = lead; i < args.size(); ++i {
                m->pack.push(args[i])
            }

            return true
        }

        if m->pack.size() != args.size() - lead {
            return false
        }

        for var i = lead; i < args.size(); ++i {
            if m->pack[i - lead] != args[i] {
                return false
            }
        }

        return true
    }

    /// `t` is `spec`'s own type pack, as its expansion `P...` reads in a
    /// canonical argument list.
    priv fn _own_pack(self, t: *Type?, spec: *Decl) -> bool {
        if t == &null || !isa<GenericParamType>(t) {
            return false
        }

        var *g = cast<GenericParamType>(t)
        return g->is_pack && g->element_of == &null && g->owner == spec
    }

    /// `binds` (a successful _matches of `spec`) are `spec`'s own
    /// parameters, each bound to itself: the arguments are the partial's
    /// own Self, named inside its body (_select takes that partial).
    priv fn _own_binds(self, spec: *Decl, const binds: [*Type?]) -> bool {
        var gps = decl_generic_params(spec)
        if gps.size() == 0 || binds.size() != gps.size() {
            return false
        }

        for var i: usize = 0; i < binds.size(); ++i {
            var *b? = binds[i]
            if b == &null || !isa<GenericParamType>(b) {
                return false
            }

            var *g = cast<GenericParamType>(unwrap!(b))
            if g->owner != spec || (g->param_index as usize) != i {
                return false
            }
        }

        return true
    }

    /// `a` is strictly more specialized than `b`: b's pattern matches a's
    /// (a's parameters standing as opaque types) and not the reverse. Two
    /// EQUIVALENT patterns are ordered by their constraints, [temp.constr.
    /// order] simplified to presence (Compiler/Spec/Generics.md#where-groups-on-generic-functions): the one with a
    /// `requires` clause is more specialized than the one without; two
    /// with clauses are unordered (C++ would order them by subsumption of
    /// their atomic constraints, which Kairo does not compute: an ambiguity
    /// here, never a different pick).
    priv fn _more_specialized(self, a: *Decl, b: *Decl) -> bool {
        var ba = self._covers(b, a)
        var ab = self._covers(a, b)
        if ba && ab {
            return decl_requires_clause(a) != &null && decl_requires_clause(b) == &null
        }

        return ba && !ab
    }

    priv fn _any_dependent(self, const args: [*Type]) -> bool {
        for var i: usize = 0; i < args.size(); ++i {
            var *t = (args)[i]
            if !is_null_addr(t) && (t->is_dependent() || t->is_instantiation_dependent()) {
                return true
            }
        }

        return false
    }

    /// ## requires-selected partials (Compiler/Spec/Generics.md#where-groups-on-generic-functions)

    /// `spec`'s `requires` clause at `binds` (its parameters' bindings):
    /// 1 holds, 0 does not, -1 undecidable here. No clause: 1. What this
    /// layer decides is pure and lock-free (it runs inside selection):
    /// integer and bool literals; `sizeof` / `alignof` of a builtin, a
    /// pointer, a fixed array of those, or a parameter bound to one;
    /// arithmetic, comparisons, `!`, `&&` / `||` (short-circuit, so a
    /// decided left side settles an undecidable right one). Anything else
    /// (a record's size, an `eval` call or constant) is -1, and the partial
    /// is not selected. A conformance (`P impl I`) reads the answer Sema
    /// gave for this instance (`cx->entry`); one not answered yet is -1
    /// too and is listed in `cx->open`.
    fn requires_holds(self, spec: *Decl, binds: *[*Type?], cx: *PartialPredCtx) -> i32 {
        var *rc? = decl_requires_clause(spec)
        if rc == &null {
            return 1
        }

        var v = self._pred(rc, spec, binds, cx)
        if !v.known {
            return -1
        }

        return if (v.v != 0) => (1) else => 0
    }

    /// What Sema answered for clause node `e` (a conjunct, or with `measure`
    /// a `sizeof` / `alignof`) at this instance: its value when it gave one,
    /// else the node is an open question (PartialOracle). A size query
    /// with no instance to carry an answer, or an instance whose arguments
    /// are still dependent, is not asked: it stays undecided.
    priv fn _asked(self, e: *Expr, cx: *PartialPredCtx, measure: bool) -> PartialPredValue {
        var out  = PartialPredValue{}
        var *en? = cx->entry
        if measure && (en == &null || self._any_dependent(unwrap!(en)->args)) {
            cx->measured = true
            return out
        }

        if en != &null {
            for var i: usize = 0; i < en->verdict_at.size(); ++i {
                if en->verdict_at[i] != e {
                    continue
                }

                if en->verdict_v[i] < 0 {
                    if measure {
                        cx->measured = true
                    } else {
                        cx->conformance = true
                    }

                    return out
                }

                out.known = true
                out.v     = en->verdict_v[i]
                return out
            }
        }

        cx->open.push(e)
        return out
    }

    priv fn _pred(self,
                  e:     *Expr?,
                  spec:  *Decl,
                  binds: *[*Type?],
                  cx:    *PartialPredCtx) -> PartialPredValue {
        var out = PartialPredValue{}
        if e == &null {
            return out
        }

        if isa<ParenExpr>(e) {
            return self._pred(cast<ParenExpr>(e)->inner, spec, binds, cx)
        }

        if isa<ConstraintExpr>(e) {
            return self._asked(unwrap!(e), cx, false)
        }

        if isa<BooleanLiteralExpr>(e) {
            out.known = true
            out.v     = if (cast<BooleanLiteralExpr>(e)->value) => (1) else => 0
            return out
        }

        if isa<IntegerLiteralExpr>(e) {
            var *il = cast<IntegerLiteralExpr>(e)
            if il->get_value_hi() != 0 || il->get_value_lo() > (i64::MAX as u64) {
                return out
            }

            out.known = true
            out.v     = (il->get_value_lo() as i64)
            return out
        }

        if isa<SizeOfExpr>(e) || isa<AlignOfExpr>(e) {
            var *ta = if (isa<SizeOfExpr>(e)) => (cast<SizeOfExpr>(e)->type_arg)
                      else => cast<AlignOfExpr>(e)->type_arg
            if is_null_addr(ta) || ta->canonical == &null {
                return out
            }

            var sz: u64 = 0
            var al: u64 = 0
            if !self._layout(ta->canonical, spec, binds, &sz, &al) {
                // a record, an enum, void or an instance: Sema's to measure
                return self._asked(unwrap!(e), cx, true)
            }

            out.known = true
            out.v     = ((if (isa<SizeOfExpr>(e)) => (sz) else => al) as i64)
            return out
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            var x  = self._pred(u->operand, spec, binds, cx)
            if !x.known {
                return out
            }

            var k = u->op_token.kind
            if k == TokenKind::OpExclaim || k == TokenKind::KwNot {
                out.known = true
                out.v     = if (x.v == 0) => (1) else => 0
                return out
            }

            if k == TokenKind::OpMinus {
                out.known = true
                out.v     = (0 as i64) - x.v
                return out
            }

            if k == TokenKind::OpPlus {
                return x
            }

            return out
        }

        if isa<BinaryOperatorExpr>(e) {
            var *bn = cast<BinaryOperatorExpr>(e)
            var k   = bn->op_token.kind
            var l   = self._pred(bn->lhs, spec, binds, cx)
            if k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
                if l.known && l.v == 0 {
                    out.known = true
                    out.v     = 0
                    return out
                }

                var r = self._pred(bn->rhs, spec, binds, cx)
                if r.known && r.v == 0 {
                    out.known = true
                    out.v     = 0
                    return out
                }

                if l.known && r.known {
                    out.known = true
                    out.v     = 1
                }

                return out
            }

            if k == TokenKind::OpPipePipe || k == TokenKind::KwOr {
                if l.known && l.v != 0 {
                    out.known = true
                    out.v     = 1
                    return out
                }

                var r = self._pred(bn->rhs, spec, binds, cx)
                if r.known && r.v != 0 {
                    out.known = true
                    out.v     = 1
                    return out
                }

                if l.known && r.known {
                    out.known = true
                    out.v     = 0
                }

                return out
            }

            var r = self._pred(bn->rhs, spec, binds, cx)
            if !l.known || !r.known {
                return out
            }

            out.known = true
            if k == TokenKind::OpLess {
                out.v = if (l.v < r.v) => (1) else => 0
                return out
            }

            if k == TokenKind::OpLessEqual {
                out.v = if (l.v <= r.v) => (1) else => 0
                return out
            }

            if k == TokenKind::OpGreater {
                out.v = if (l.v > r.v) => (1) else => 0
                return out
            }

            if k == TokenKind::OpGreaterEqual {
                out.v = if (l.v >= r.v) => (1) else => 0
                return out
            }

            if k == TokenKind::OpEqualEqual {
                out.v = if (l.v == r.v) => (1) else => 0
                return out
            }

            if k == TokenKind::OpExclaimEqual {
                out.v = if (l.v != r.v) => (1) else => 0
                return out
            }

            if k == TokenKind::OpPlus {
                out.v = l.v + r.v
                return out
            }

            if k == TokenKind::OpMinus {
                out.v = l.v - r.v
                return out
            }

            if k == TokenKind::OpStar {
                out.v = l.v * r.v
                return out
            }

            if k == TokenKind::OpSlash && r.v != 0 {
                out.v = l.v / r.v
                return out
            }

            if k == TokenKind::OpPercent && r.v != 0 {
                out.v = l.v % r.v
                return out
            }

            out.known = false
            return out
        }

        return out
    }

    /// Size and alignment in bytes of `t` with `spec`'s parameters read
    /// through `binds`, for the types whose layout is target arithmetic
    /// only (EnumLayoutQuery::size_of's first rows); false for anything
    /// else, records included.
    priv fn _layout(self,
                    t:     *Type?,
                    spec:  *Decl,
                    binds: *[*Type?],
                    size:  *u64,
                    align: *u64) -> bool {
        if t == &null {
            return false
        }

        var *c? = t
        while isa_and_present<QualifiedType>(c) {
            c = cast<QualifiedType>(unwrap!(c))->inner
        }

        if isa_and_present<GenericParamType>(c) {
            var *g = cast<GenericParamType>(unwrap!(c))
            if g->owner != spec || g->is_pack || (g->param_index as usize) >= binds->size() {
                return false
            }

            var *b? = (*binds)[g->param_index as usize]
            if b == &null || b->canonical == &null || b->is_dependent() {
                return false
            }

            return self._layout(b->canonical, spec, binds, size, align)
        }

        if isa_and_present<FixedArrayType>(c) {
            var *fa = cast<FixedArrayType>(unwrap!(c))
            if !fa->has_number() {
                return false
            }

            var es: u64 = 0
            var ea: u64 = 0
            if !self._layout(fa->element, spec, binds, &es, &ea) {
                return false
            }

            *size  = es * (fa->size_bits as u64)
            *align = ea
            return true
        }

        if isa_and_present<BuiltinType>(c) || isa_and_present<PointerType>(c) {
            if isa_and_present<BuiltinType>(c) && cast<BuiltinType>(unwrap!(c))->lang_decl != &null {
                return false
            }

            if unwrap!(c)->size_bits == 0 || unwrap!(c)->align_bits == 0 || unwrap!(c)->size_bits % 8 != 0 {
                return false
            }

            *size  = ((unwrap!(c)->size_bits / 8) as u64)
            *align = ((unwrap!(c)->align_bits / 8) as u64)
            return true
        }

        return false
    }

    priv fn _covers(self, general: *Decl, special: *Decl) -> bool {
        var sp            = decl_spec_args(special)
        var args: [*Type]
        for var i: usize = 0; i < sp.size(); ++i {
            if is_null_addr(sp[i]) || sp[i]->canonical == &null {
                return false
            }

            args.push(unwrap!(sp[i]->canonical))
        }

        var binds: [*Type?]
        return self._matches(general, args, &binds)
    }

    /// Exact structural match, never a conversion: a partial is chosen by
    /// what the argument IS. Canonicals are hash-consed, so a pattern with
    /// no parameter in it matches by identity. A qualifier must match
    /// exactly: `const P` against `const volatile i32` (C++ would bind
    /// P := volatile i32) needs the type store to build the remainder,
    /// which this layer does not hold, so it is a non-match, never a wrong
    /// binding. A parameter binds one type: never an argument that is
    /// itself a pack's expansion (`X<A, Rest...>` named in a generic
    /// body), which only the pattern's pack takes (_match_seq). The pack
    /// is bound there, so one met here does not end its list: no match.
    priv fn _match(self, p: *Type?, a: *Type?, spec: *Decl, m: *PartialMatch) -> bool {
        if p == &null || a == &null {
            return false
        }

        // Identity settles a concrete pattern only: a dependent one matched
        // against itself (a partial's own Self) must still bind its params.
        if p == a && !p->is_dependent() {
            return true
        }

        if isa<GenericParamType>(p) {
            var *g = cast<GenericParamType>(p)
            if g->owner == spec {
                var idx = (g->param_index as usize)
                if g->is_pack || idx >= m->one.size() {
                    return false
                }

                if isa<GenericParamType>(a)
                    && cast<GenericParamType>(a)->is_pack
                    && cast<GenericParamType>(a)->element_of == &null {
                    return false
                }

                if m->one[idx] == &null {
                    m->one[idx] = a
                    return true
                }

                return m->one[idx] == a
            }

            return p == a // another template's parameter: only itself.
        }

        if !p->is_dependent() { // concrete and not identical.
            return false
        }

        if p->kind != a->kind {
            return false
        }

        match p->kind {
            case TypeKind::PointerType {
                var *pp = cast<PointerType>(p)
                var *ap = cast<PointerType>(a)
                if pp->is_unsafe_ptr != ap->is_unsafe_ptr {
                    return false
                }

                return self._match(pp->pointee, ap->pointee, spec, m)
            } case TypeKind::QualifiedType {
                var *pq = cast<QualifiedType>(p)
                var *aq = cast<QualifiedType>(a)
                if pq->quals != aq->quals {
                    return false
                }

                return self._match(pq->inner, aq->inner, spec, m)
            } case TypeKind::NullableType {
                return self._match(
                    cast<NullableType>(p)->inner,
                    cast<NullableType>(a)->inner,
                    spec,
                    m,
                )
            } case TypeKind::FixedArrayType {
                if p->size_bits != a->size_bits {
                    return false
                }

                // `T[]` and `T[0]` share an extent of 0 and nothing else.
                if cast<FixedArrayType>(p)->is_incomplete != cast<FixedArrayType>(
                    a,
                )->is_incomplete {
                    return false
                }

                return self._match(
                    cast<FixedArrayType>(p)->element,
                    cast<FixedArrayType>(a)->element,
                    spec,
                    m,
                )
            } case TypeKind::FunctionPointerType {
                var *pf = cast<FunctionPointerType>(p)
                var *af = cast<FunctionPointerType>(a)
                if pf->params.size() != af->params.size() {
                    return false
                }

                for var i: usize = 0; i < pf->params.size(); ++i {
                    if pf->modes[i] != af->modes[i] {
                        return false
                    }

                    if !self._match(pf->params[i], af->params[i], spec, m) {
                        return false
                    }
                }

                if pf->return_type == &null || af->return_type == &null {
                    return pf->return_type == af->return_type
                }

                return self._match(pf->return_type, af->return_type, spec, m)
            } case TypeKind::RecordType {
                // `Box<P>` against `Box<i32>`: the same template (an instance
                // node and an explicit spec both lead back to the primary),
                // then argument by argument.
                var *pr = cast<RecordType>(p)
                var *ar = cast<RecordType>(a)
                if decl_pattern(pr->decl) != decl_pattern(ar->decl) {
                    return false
                }

                var pl: [*Type]
                var al: [*Type]
                for var i: usize = 0; i < pr->args.size(); ++i {
                    pl.push(pr->args[i])
                }

                for var i: usize = 0; i < ar->args.size(); ++i {
                    al.push(ar->args[i])
                }

                return self._match_seq(pl, al, spec, m)
            } default {
                return false
            }
        }
    }

    /// # Conformance rows

    /// The row for (`conformer`, `iface`), or null if none was recorded.
    pub fn row_find(self, conformer: *Type, iface: *Type?) -> *ConformanceRow? {
        var rlock = RegistryRead(self._read_mutex())
        return self._row_probe(conformer, iface)
    }

    /// Record `r` (built by the caller, outside the lock) unless a row for
    /// its key already exists; either way returns THE row for the key, so
    /// two TUs that both built one agree on a single identity.
    pub fn row_add(self, r: *ConformanceRow?) -> *ConformanceRow? {
        if self._frozen_now() {
            self._frozen_write("row_add")
        }

        if r == &null {
            return &null
        }

        var lock  = kairo::std::LockGuard(self._mu)
        var *hit? = self._row_probe(r->conformer, r->iface)
        if hit != &null {
            return hit
        }

        return self._row_enter(self._row_copy(r))
    }

    /// Enter `row`, which the table does not hold, unless its key is taken;
    /// THE row for the key. Caller holds the lock
    priv fn _row_enter(self, row: *ConformanceRow) -> *ConformanceRow {
        var *hit? = self._row_probe(row->conformer, row->iface)
        if hit != &null {
            return hit
        }

        var rk = self._row_hash(row->conformer, row->iface)
        var ck                       = self._conformer_hash(row->conformer)
        var same: *[*ConformanceRow] = &self._rows[rk]
        push_small(same, row)
        var by_conformer: *[*ConformanceRow] = &self._rows_by_conformer[ck]
        push_small(by_conformer, row)
        return row
    }

    /// Record `rows`, detached ones (row_detached) that may name each other,
    /// in one step: no other TU sees one of them without the rest. Each
    /// element is then THE row for its key
    pub fn rows_add(self, rows: *[*ConformanceRow]) {
        if self._frozen_now() {
            self._frozen_write("rows_add")
        }

        var lock                   = kairo::std::LockGuard(self._mu)
        var was: [*ConformanceRow]
        for var i: usize = 0; i < rows->size(); ++i {
            was.push((*rows)[i])
            (*rows)[i] = self._row_enter((*rows)[i])
        }

        for var i: usize = 0; i < rows->size(); ++i {
            var *r = was[i]
            if (*rows)[i] != r {
                continue
            }

            var assoc: [*ConformanceRow]
            var bound: [*ConformanceRow]
            for var k: usize = 0; k < r->assoc_rows.size(); ++k {
                assoc.push(
                    InstantiationRegistry::_entered(
                        r->assoc_rows[k],
                        &was,
                        rows,
                    ),
                )
            }

            for var k: usize = 0; k < r->bound_rows.size(); ++k {
                bound.push(
                    InstantiationRegistry::_entered(
                        r->bound_rows[k],
                        &was,
                        rows,
                    ),
                )
            }

            r->assoc_rows = self._freeze_vec(&assoc)
            r->bound_rows = self._freeze_vec(&bound)
            if r->covered_by != &null {
                r->covered_by = InstantiationRegistry::_entered(
                    unwrap!(r->covered_by),
                    &was,
                    rows,
                )
            }
        }
    }

    /// The row `now` has where `was` has `r`; `r` when it is not in `was`
    priv static fn _entered(r:   *ConformanceRow,
                            was: *[*ConformanceRow],
                            now: *[*ConformanceRow]) -> *ConformanceRow {
        for var i: usize = 0; i < was->size(); ++i {
            if (*was)[i] == r {
                return (*now)[i]
            }
        }

        return r
    }

    /// `more` joins `row`'s bound_rows, each once: the rows its witnesses'
    /// bodies need are found after `row` is in the table, since a body may
    /// need `row` itself. A reader before the freeze takes the lock
    /// (row_in_place); EmitWitness reads it after.
    pub fn row_add_bounds(self, row: *ConformanceRow, more: *[*ConformanceRow]) {
        if self._frozen_now() {
            self._frozen_write("row_add_bounds")
        }

        var lock                   = kairo::std::LockGuard(self._mu)
        var all: [*ConformanceRow]
        for var i: usize = 0; i < row->bound_rows.size(); ++i {
            all.push(row->bound_rows[i])
        }

        for var i: usize = 0; i < more->size(); ++i {
            if !((*more)[i] in all) {
                all.push((*more)[i])
            }
        }

        row->bound_rows = self._freeze_vec(&all)
    }

    /// Every table row whose conformer is `conformer` (canonically, either
    /// side unqualified), in the order they were added, appended to `out`.
    pub fn rows_of(self, conformer: *Type?, out: *[*ConformanceRow]) {
        if conformer == &null || is_null_addr(out) {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var it = self._rows_by_conformer.find(self._conformer_hash(conformer))
        if it == self._rows_by_conformer.end() {
            return
        }

        var *want? = canon_unqual(conformer)
        for var i: usize = 0; i < it->second.size(); ++i {
            if canon_unqual(it->second[i]->conformer) == want {
                out->push(it->second[i])
            }
        }
    }

    /// A copy of `r` that is NOT recorded: one TU's requirement match that
    /// must not become the table's row (it failed, or it clashes with the
    /// table's; ConformanceRow::hidden / clash). Lives as long as the table.
    pub fn row_detached(self, r: *ConformanceRow?) -> *ConformanceRow? {
        if self._frozen_now() {
            self._frozen_write("row_detached")
        }

        if r == &null {
            return &null
        }

        var lock = kairo::std::LockGuard(self._mu)
        var *row = self._row_copy(r)
        row->hidden  = r->hidden
        row->clash   = r->clash
        row->refused = r->refused
        return row
    }

    /// Every row any list holds, once, appended to `out`. The caller holds
    /// the lock.
    priv fn _all_rows(self, out: *[*ConformanceRow]) {
        var seen = llvm::DenseSet<u64>()
        for var it = self._rows.begin(); it != self._rows.end(); ++it {
            for var k: usize = 0; k < it->second.size(); ++k {
                if seen.insert(it->second[k] as usize as u64).second {
                    out->push(it->second[k])
                }
            }
        }

        for var it = self._declared.begin(); it != self._declared.end(); ++it {
            for var k: usize = 0; k < it->second.size(); ++k {
                if seen.insert(it->second[k] as usize as u64).second {
                    out->push(it->second[k])
                }
            }
        }

        for var i: usize = 0; i < self._order.size(); ++i {
            for var k: usize = 0; k < self._order[i]->rows.size(); ++k {
                if seen.insert(self._order[i]->rows[k] as usize as u64).second {
                    out->push(self._order[i]->rows[k])
                }
            }
        }
    }

    /// The rows TU `fid` sees (ConformanceRow::seen_by) whose bodies no
    /// lowering has built yet (ConformanceRow::bodies_done), appended to
    /// `out`.
    pub fn rows_without_bodies(self, fid: u32, out: *[*ConformanceRow]) {
        var rlock                   = RegistryRead(self._read_mutex())
        var all:  [*ConformanceRow]
        self._all_rows(&all)
        for var i: usize = 0; i < all.size(); ++i {
            if !all[i]->bodies_done && fid in all[i]->seen_by {
                out->push(all[i])
            }
        }
    }

    /// ConformanceRow::in_place under the lock: `row`'s bound_rows may grow
    /// (row_add_bounds) while another TU builds its bodies.
    pub fn row_in_place(self, row: *ConformanceRow, t: *Type?, m: *Decl?) -> bool {
        var rlock = RegistryRead(self._read_mutex())
        return row->in_place(t, m)
    }

    /// `row`'s bodies (ConformanceRow::bodies), unless another TU's
    /// lowering set them first: the same row's bodies are the same Kairo
    /// whichever TU builds them.
    pub fn row_set_bodies(self, row: *ConformanceRow, bodies: *[*FunctionDecl?]) {
        if self._frozen_now() {
            self._frozen_write("row_set_bodies")
        }

        var lock = kairo::std::LockGuard(self._mu)
        if row->bodies_done {
            return
        }

        for var i: usize = 0; i < bodies->size(); ++i {
            row->bodies.push((*bodies)[i])
        }

        row->bodies_done = true
    }

    /// `row` is usable in TU `fid` (ConformanceRow::seen_by), once.
    pub fn row_mark_visible(self, row: *ConformanceRow?, fid: u32) {
        if self._frozen_now() {
            self._frozen_write("row_mark_visible")
        }

        if row == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < row->seen_by.size(); ++i {
            if row->seen_by[i] == fid {
                return
            }
        }

        row->seen_by.push(fid)
    }

    /// TU `fid` is already known to be able to use `row`.
    pub fn row_visible_in(self, row: *ConformanceRow?, fid: u32) -> bool {
        if row == &null {
            return false
        }

        var rlock = RegistryRead(self._read_mutex())
        for var i: usize = 0; i < row->seen_by.size(); ++i {
            if row->seen_by[i] == fid {
                return true
            }
        }

        return false
    }

    /// `l`'s elements, copied into the arena: a caller's row may view its
    /// own locals (Conformance::conforms). Caller holds the lock.
    priv fn <T> _freeze(self, l: FrozenList<T>) -> FrozenList<T> {
        var out = FrozenList<T>::empty()
        if l.count == 0 {
            return out
        }

        var mem: unsafe *void = self._arena.alloc(
            sizeof(T) * l.count,
            alignof(T),
        )

        __builtin_copy(
            unsafe (mem as unsafe *u8),
            unsafe (l.items as unsafe *const u8),
            sizeof(T) * l.count,
        )

        out.from_raw(unsafe (mem as unsafe *T), l.count)
        return out
    }

    /// _freeze of a vector's elements. Trivially copyable T only: an owning
    /// T goes through FrozenList::from_vec_owned with `_cleanups`. Caller
    /// holds the lock.
    priv fn <T> _freeze_vec(self, v: *[T]) -> FrozenList<T> {
        if v->is_empty() {
            return FrozenList<T>::empty()
        }

        var view = FrozenList<T>::empty()
        view.from_raw(unsafe (unwrap!(v->c_ptr_mutable()) as unsafe *T), v->size())
        return self._freeze(view)
    }

    /// Caller holds the lock.
    priv fn _row_copy(self, r: *ConformanceRow) -> *ConformanceRow {
        var row: *ConformanceRow = unsafe (self._cleanups.make<ConformanceRow>(
            &self._arena,
        ) as *ConformanceRow)
        row->conformer     = r->conformer
        row->iface         = r->iface
        row->iface_decl    = r->iface_decl
        row->declared      = r->declared
        row->covered_by    = r->covered_by
        row->view          = r->view
        row->ok            = r->ok
        row->witnesses     = self._freeze(r->witnesses)
        row->reqs          = self._freeze(r->reqs)
        row->ext_args      = self._freeze(r->ext_args)
        row->ext_arg_count = self._freeze(r->ext_arg_count)
        row->sources       = self._freeze(r->sources)
        row->seen_by       = r->seen_by.copy()
        row->assoc_types   = self._freeze(r->assoc_types)
        row->assoc_rows    = self._freeze(r->assoc_rows)
        row->bound_rows    = self._freeze(r->bound_rows)
        return row
    }

    /// Record `row` as declared by `by`. Once per pair: a decl's TU
    /// checks it once, but a re-run must not double the list.
    pub fn declare_row(self, by: *Decl?, row: *ConformanceRow?) {
        if self._frozen_now() {
            self._frozen_write("declare_row")
        }

        if by == &null || row == &null {
            return
        }

        var lock                    = kairo::std::LockGuard(self._mu)
        var l:   *[*ConformanceRow] = &self._declared[by as usize as u64]
        for var i: usize = 0; i < l->size(); ++i {
            if (*l)[i] == row {
                return
            }
        }

        push_small(l, row)
    }

    /// The rows `by` declared, in declaration order, appended to `out`.
    pub fn declared_rows(self, by: *Decl?, out: *[*ConformanceRow]) {
        if by == &null || is_null_addr(out) {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        var it    = self._declared.find(by as usize as u64)
        if it == self._declared.end() {
            return
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            out->push(it->second[i])
        }
    }

    /// `inner` is reached by `outer`'s body (ConformanceChecking's reach).
    /// Once per pair; `inner` keeps its first reacher. An instance that
    /// reaches itself (`f<T>` calling `f<T>`) records nothing. `at`: only on
    /// the receiver of `outer`'s on_owners[at].
    pub fn add_reach(self, outer: *InstanceEntry?, inner: *InstanceEntry?, at: usize = usize::MAX) {
        if self._frozen_now() {
            self._frozen_write("add_reach")
        }

        if outer == &null || inner == &null || outer == inner {
            return
        }

        var lock                    = kairo::std::LockGuard(self._mu)
        var list: *[*InstanceEntry] = &outer->reached
        if at != usize::MAX {
            list = &outer->on_owners[at].reached
        }

        for var i: usize = 0; i < list->size(); ++i {
            if (*list)[i] == inner {
                return
            }
        }

        list->push(inner)
        if inner->reached_by == &null {
            inner->reached_by = outer
        }
    }

    /// Member template `e` is used, from `site`, on the receiver `owners` are
    /// (OwnerReach::owners): its index in on_owners the first time, when the
    /// caller walks the body for it, usize::MAX every later time.
    pub fn add_owner(self,
                     e:            *InstanceEntry,
                     const owners: [*InstanceEntry],
                     site:         SourceRange) -> usize {
        if self._frozen_now() {
            self._frozen_write("add_owner")
        }

        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < e->on_owners.size(); ++i {
            var *have = &e->on_owners[i].owners
            var same  = have->size() == owners.size()
            for var k: usize = 0; same && k < owners.size(); ++k {
                same = (*have)[k] == owners[k]
            }

            if same {
                return usize::MAX
            }
        }

        var fresh = OwnerReach()
        for var k: usize = 0; k < owners.size(); ++k {
            fresh.owners.push(owners[k])
        }

        e->on_owners.push(fresh)
        var at = e->on_owners.size() - 1
        self._owner_uses.push(OwnerUse { entry: e, at: at, site: site })
        return at
    }

    /// The receivers recorded for the member templates in `of`, each handed
    /// out once, appended to `out` in first-use order. The rest stay: the
    /// file that declares such a member may not have been checked yet.
    pub fn take_owner_uses(self, const of: [*Decl], out: *[OwnerUse]) {
        if self._frozen_now() {
            self._frozen_write("take_owner_uses")
        }

        var want = llvm::DenseSet<u64>()
        for var k: usize = 0; k < of.size(); ++k {
            want.insert(of[k] as usize as u64)
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._owner_uses.retain(
            fn (u: *const OwnerUse) |const *want, out| -> bool {
                var *p? = u->entry->primary
                if p == &null || want->count(unwrap!(p) as usize as u64) == 0 {
                    return true
                }

                out->push(*u)
                return false
            },
        )
    }

    /// Drops every receiver not handed out: a retraction, which clears each
    /// entry's on_owners.
    pub fn forget_owner_uses(self) {
        var lock = kairo::std::LockGuard(self._mu)
        self._owner_uses.clear()
    }

    /// `e`'s on_owners[at], appended to `owners` and `out`, a copy as
    /// reached_of's. False past the last one.
    pub fn owner_reach_of(self,
                          e:      *InstanceEntry,
                          at:     usize,
                          owners: *[*InstanceEntry],
                          out:    *[*InstanceEntry]) -> bool {
        var rlock = RegistryRead(self._read_mutex())
        if at >= e->on_owners.size() {
            return false
        }

        var *o = &e->on_owners[at]
        for var i: usize = 0; i < o->owners.size(); ++i {
            owners->push(o->owners[i])
        }

        for var i: usize = 0; i < o->reached.size(); ++i {
            out->push(o->reached[i])
        }

        return true
    }

    /// `e`'s reached instances, in reach order, appended to `out`. A copy:
    /// a later TU's reach may still append to the entry's own list.
    pub fn reached_of(self, e: *InstanceEntry?, out: *[*InstanceEntry]) {
        if e == &null || is_null_addr(out) {
            return
        }

        var rlock = RegistryRead(self._read_mutex())
        for var i: usize = 0; i < e->reached.size(); ++i {
            out->push(e->reached[i])
        }
    }

    /// Union `rows`, what one TU's check of `e` found, into its
    /// program-wide list (InstanceEntry::rows, Compiler/Spec/Interfaces.md#program-wide-rows-per-tu-visibility): each row once,
    /// a new one after every earlier one, so the order is first-found order
    /// and the same on every run. Never a first-writer: a TU that checks
    /// the instance after another adds what it found, however it differs.
    pub fn add_rows(self, e: *InstanceEntry?, rows: *[*ConformanceRow]) {
        if self._frozen_now() {
            self._frozen_write("add_rows")
        }

        if e == &null || is_null_addr(rows) {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < rows->size(); ++i {
            var *r   = (*rows)[i]
            var have = false
            for var k: usize = 0; k < e->rows.size(); ++k {
                var *o = e->rows[k]
                // Each ask makes a refused row anew (row_detached).
                if o == r
                    || r->refused
                        && o->refused
                        && o->conformer == r->conformer
                        && o->iface == r->iface {
                    have = true
                    break
                }
            }

            if !have {
                push_small(&e->rows, r)
            }
        }

        e->rows_done = true
    }

    /// Take `l` for `e`: true to the first caller only, which then
    /// does the work the latch guards (reports, computes). The only
    /// writer of the latches, bar Retract's live-check re-arm,
    /// which runs with the pool quiescent.
    ///
    /// No lock: the latch byte is exchanged atomically, so exactly one
    /// caller sees it go from false to true. A plain load first, since
    /// most callers find it taken.
    pub fn claim(self, e: *InstanceEntry?, l: InstanceLatch) -> bool {
        if self._frozen_now() {
            self._frozen_write("claim")
        }

        if e == &null {
            return false
        }

        if self._latched(e, l) {
            return false
        }

        return !__builtin_atomic_exchange(
            unsafe (self._latch(e, l) as *bool),
            true,
            MemoryOrder::AcqRel,
        )
    }

    /// `l` is already taken for `e`: a later claim is sure to lose. A
    ///    false answer can go stale at once (another thread may take it),
    ///    which is why a front that sees one only records the mention.
    pub fn taken(self, e: *InstanceEntry?, l: InstanceLatch) -> bool {
        return e != &null && self._latched(e, l)
    }

    priv fn _latched(self, e: *InstanceEntry, l: InstanceLatch) -> bool {
        return __builtin_atomic_load(
            unsafe (self._latch(e, l) as *const bool),
            MemoryOrder::Acquire,
        )
    }

    priv fn _latch(self, e: *InstanceEntry, l: InstanceLatch) -> unsafe *bool {
        match l {
            case InstanceLatch::Ambiguity {
                return unsafe &e->ambiguity_reported
            } case InstanceLatch::Undecided {
                return unsafe &e->undecided_reported
            } case InstanceLatch::PanicChecked {
                return unsafe &e->panic_checked
            } case InstanceLatch::PanicDone {
                return unsafe &e->panic_done
            } case InstanceLatch::ExtentChecked {
                return unsafe &e->extent_checked
            } case InstanceLatch::LayoutSwept {
                return unsafe &e->layout_swept
            }
        }
    }

    /// # Sweeps: what is still open for a latch

    /// The entries latch `l`'s sweep may still act on, in worklist order
    /// (collect()'s), appended to `out`, which comes in empty: every entry
    /// queued for `l` whose latch is not taken. The PanicChecked,
    /// PanicDone and ExtentChecked queues hold every entry made live whose
    /// args are not dependent (dep_args), the LayoutSwept queue every entry
    /// minted. An entry the sweep leaves unclaimed is handed out again by
    /// the next call; a taken one leaves the queue here.
    ///
    /// `upto`: only entries keyed at or before that rank (collect_upto's
    /// cut); later ones stay queued. `owners`: only entries whose body can
    /// be one of these decls, by the instance_body rule: the entries of a
    /// primary in `owners`, and of every primary with a registered partial
    /// (whose body may be one of its partials, or whose selection may
    /// still wait). `formed`: also every entry whose panic set note_formed
    /// gave that fid, taken or not, keyed at or before `upto`.
    ///
    /// The driver thread's, between its groups' passes; the queues are
    /// written under the lock by mark_live and the mint, which fronts
    /// reach too.
    pub fn pending(self,
                   l:      InstanceLatch,
                   out:    *[*InstanceEntry],
                   upto:   u64          = u64::MAX,
                   owners: *[*Decl]?    = null,
                   formed: u32          = u32::MAX) {
        if self._frozen_now() {
            self._frozen_write("pending")
        }

        var lock = kairo::std::LockGuard(self._mu)
        var *q   = &self._pend[l as u8 as usize]
        if owners == &null {
            var empty: [u64]
            for var it = q->begin(); it != q->end(); ++it {
                self._take(&it->second, l, upto, out)
                if it->second.is_empty() {
                    empty.push(it->first)
                }
            }

            for var k: usize = 0; k < empty.size(); ++k {
                q->erase(empty[k])
            }
        } else {
            var seen        = llvm::DenseSet<u64>()
            var keys: [u64]
            for var i: usize = 0; i < owners->size(); ++i {
                var k = (*owners)[i] as usize as u64
                if !seen.contains(k) {
                    seen.insert(k)
                    keys.push(k)
                }
            }

            for var it = self._partials.begin(); it != self._partials.end(); ++it {
                if !seen.contains(it->first) {
                    seen.insert(it->first)
                    keys.push(it->first)
                }
            }

            for var k: usize = 0; k < keys.size(); ++k {
                var it = q->find(keys[k])
                if it == q->end() {
                    continue
                }

                self._take(&it->second, l, upto, out)
                if it->second.is_empty() {
                    q->erase(it)
                }
            }
        }

        if formed != u32::MAX {
            var it = self._formed_in.find(formed as u64)
            if it != self._formed_in.end() {
                for var i: usize = 0; i < it->second.size(); ++i {
                    var *e = it->second[i]
                    if e->formed_fid == formed && e->ord_rank <= upto {
                        out->push(e)
                    }
                }
            }
        }

        // The worklist is sorted by key and every key is one request's, so
        // sorting by key is collect()'s order. An entry both queued and
        // formed here comes out twice, side by side.
        out->sort_by(
            fn (a: *const *InstanceEntry, b: *const *InstanceEntry) -> Ordering {
                if (*a)->ord_rank != (*b)->ord_rank {
                    return (*a)->ord_rank <=> (*b)->ord_rank
                }

                return (*a)->ord_seq <=> (*b)->ord_seq
            },
        )

        var n: usize = 0
        for var i: usize = 0; i < out->size(); ++i {
            if n > 0 && (*out)[n - 1] == (*out)[i] {
                continue
            }

            (*out)[n] = (*out)[i]
            n += 1
        }

        while out->size() > n {
            out->pop()
        }
    }

    /// Put `e` in `l`'s queue unless it is there or `l` is taken. Under the
    /// lock.
    priv fn _queue(self, e: *InstanceEntry, l: InstanceLatch) {
        var bit = (1 as u8) << (l as u8)
        if (e->queued & bit) != 0 || self._latched(e, l) {
            return
        }

        e->queued = e->queued | bit
        var key = (if (e->primary != null) => (unwrap!(e->primary) as usize) else => (0 as usize)) as u64
        self._pend[l as u8 as usize][key].push(e)
    }

    /// One queue bucket: a taken entry leaves it, every other one stays and
    /// goes to `out` when keyed at or before `upto`. Under the lock.
    priv fn _take(self,
                  list: *[*InstanceEntry],
                  l:    InstanceLatch,
                  upto: u64,
                  out:  *[*InstanceEntry]) {
        var bit       = (1 as u8) << (l as u8)
        var n:  usize = 0
        for var i: usize = 0; i < list->size(); ++i {
            var *e = (*list)[i]
            if self._latched(e, l) {
                e->queued = e->queued & ~bit
                continue
            }

            (*list)[n] = e
            n += 1
            if e->ord_rank <= upto {
                out->push(e)
            }
        }

        while list->size() > n {
            list->pop()
        }
    }

    pub fn mark_failed(self, e: *InstanceEntry?) {
        if self._frozen_now() {
            self._frozen_write("mark_failed")
        }

        if e == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        e->failed = true
    }

    /// ## a live check's sweep (Tooling/LiveCheck.k, before it frees trees)

    /// The nodes minted for the entries drop_entries took out since the
    /// last sweep_dead: dead with them, and still in this arena.
    pub fn dead_shells(self, out: *llvm::DenseSet<u64>) {
        if self._frozen_now() {
            self._frozen_write("dead_shells")
        }

        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < self._dropped.size(); ++i {
            var *e = self._dropped[i]
            if e->decl != &null && e->decl != e->primary && !e->is_explicit {
                out->insert((if (e->decl != null) => (unwrap!(e->decl) as usize) else => (0 as usize)) as u64)
            }
        }
    }

    priv fn _decl_dead(self,
                       d:      *Decl?,
                       dead:   *kairo::AddrRanges,
                       shells: *llvm::DenseSet<u64>) -> bool {
        return d != &null
            && (dead->has(unsafe (d as unsafe *const void)) || shells->contains(d as usize as u64))
    }

    priv fn _row_dead(self,
                      r:      *ConformanceRow,
                      dead:   *kairo::AddrRanges,
                      types:  *llvm::DenseSet<u64>,
                      shells: *llvm::DenseSet<u64>,
                      rows:   *llvm::DenseSet<u64>) -> bool {
        if types->contains(type_word(r->conformer) as u64)
            || types->contains(type_word(r->iface) as u64) {
            return true
        }

        if self._decl_dead(r->iface_decl, dead, shells)
            || self._decl_dead(r->declared, dead, shells)
            || self._decl_dead(r->hidden, dead, shells) {
            return true
        }

        for var i: usize = 0; i < r->witnesses.size(); ++i {
            if self._decl_dead(r->witnesses[i], dead, shells) {
                return true
            }
        }

        for var i: usize = 0; i < r->reqs.size(); ++i {
            if self._decl_dead(r->reqs[i], dead, shells) {
                return true
            }
        }

        for var i: usize = 0; i < r->ext_args.size(); ++i {
            if types->contains(r->ext_args[i] as usize as u64) {
                return true
            }
        }

        for var i: usize = 0; i < r->sources.size(); ++i {
            if types->contains(r->sources[i] as usize as u64) {
                return true
            }
        }

        for var i: usize = 0; i < r->assoc_types.size(); ++i {
            if types->contains(type_word(r->assoc_types[i]) as u64) {
                return true
            }
        }

        for var i: usize = 0; i < r->assoc_rows.size(); ++i {
            if rows->contains(r->assoc_rows[i] as usize as u64) {
                return true
            }
        }

        for var i: usize = 0; i < r->bound_rows.size(); ++i {
            if rows->contains(r->bound_rows[i] as usize as u64) {
                return true
            }
        }

        return (r->covered_by != &null && rows->contains(unwrap!(r->covered_by) as usize as u64))
            || (r->clash != &null && rows->contains(unwrap!(r->clash) as usize as u64))
    }

    priv fn _rows_filter(self, l: *[*ConformanceRow], rows: *llvm::DenseSet<u64>) {
        l->retain(
            fn (x: *const *ConformanceRow) |rows| -> bool {
                return !rows->contains(*x as usize as u64)
            },
        )
    }

    /// takes out of the conformance tables every row that names
    /// something of a dead tree (`dead`: its address ranges; `types`: the canonicals CanonicalTypeStore::sweep took out; the
    /// dropped entries' nodes) or another such row, and clears what
    /// the dropped entries and their nodes still point at. Returns
    /// how many rows went.
    ///
    /// A row holds the declarations that implement a conformance;
    /// the declared rows are keyed by the declaring declaration's
    /// address. A file whose `impl` is re-read declares its rows
    /// again; a freed tree's row would be read at a freed address,
    /// and its key met by a new declaration.
    ///
    /// ### Parameters
    /// - `rows_only`: a retraction's call (`dead`: the trees about to be
    ///   re-read, still allocated): the rows leave the
    ///   tables, so the re-check builds them from the new
    ///   text, and nothing is cleared yet (a queued file's
    ///   old tree may hold one until its turn).
    pub fn sweep_dead(self,
                      dead:      *kairo::AddrRanges,
                      types:     *llvm::DenseSet<u64>,
                      rows_only: bool) -> usize {
        if self._frozen_now() {
            self._frozen_write("sweep_dead")
        }

        var lock = kairo::std::LockGuard(self._mu)
        // A retracted file's specializations, and those of a retracted
        // primary, leave the table with their trees.
        for var it = self._fn_specs.begin(); it != self._fn_specs.end(); ++it {
            var unsafe *v            = it->second
            var        keep: [*Decl]
            if !dead->has(unsafe ((it->first as usize) as unsafe *const void)) {
                for var i: usize = 0; i < v->size(); ++i {
                    if !dead->has(unsafe ((*v)[i] as unsafe *const void)) {
                        keep.push((*v)[i])
                    }
                }
            }

            v->clear()
            for var i: usize = 0; i < keep.size(); ++i {
                v->push(keep[i])
            }
        }

        // A retracted generic's literals go with its tree: a new
        // declaration may take the freed address.
        var bare: [u64]
        for var it = self._extent_lits.begin(); it != self._extent_lits.end(); ++it {
            if dead->has(unsafe ((it->first as usize) as unsafe *const void)) {
                bare.push(it->first)
            }
        }

        for var i: usize = 0; i < bare.size(); ++i {
            self._extent_lits.erase(bare[i])
        }

        // A mixin cast or place goes with its tree, or with its base's.
        self._mixin_casts.retain(
            fn (c: *const MixinCast) |dead| -> bool {
                return !dead->has(unsafe (c->node as usize as unsafe *const void))
                    && !dead->has(unsafe (unwrap!(c->base) as unsafe *const void))
            },
        )

        self._mixin_sites.retain(
            fn (s: *const MixinSite) |dead| -> bool {
                for var k: usize = 0; k < s->bases.size(); ++k {
                    if dead->has(unsafe (s->bases[k] as unsafe *const void)) {
                        return false
                    }
                }

                return !dead->has(
                    unsafe (s->node as usize as unsafe *const void),
                )
            },
        )

        // Reported with a cast that is gone: another may take its place.
        for var i: usize = 0; i < self._mixin_sites.size(); ++i {
            if dead->has(
                unsafe (self._mixin_sites[i].told as usize as unsafe *const void),
            ) {
                self._mixin_sites[i].told = 0
            }
        }

        // As the literals: a retracted generic's `void` uses go with it.
        var vof: [*Decl]
        var vat: [u32]
        for var i: usize = 0; i < self._void_of.size(); ++i {
            if !dead->has(unsafe (self._void_of[i] as unsafe *const void)) {
                vof.push(self._void_of[i])
                vat.push(self._void_at[i])
            }
        }

        self._void_seen.clear()
        for var i: usize = 0; i < vof.size(); ++i {
            self._void_seen.insert(
                (vof[i] as usize as u64) * (64 as u64) + (vat[i] as u64),
            )
        }

        self._void_of = vof
        self._void_at = vat

        for var it = self._site_guards.begin(); it != self._site_guards.end(); ++it {
            if it->second.size() > 0
                && dead->has(unsafe (unwrap!(it->second[0].owner) as unsafe *const void)) {
                it->second.clear()
            }
        }

        var gone: [u64]
        for var it = self._sure_sites.begin(); it != self._sure_sites.end(); ++it {
            if dead->has(unsafe ((it->first as usize) as unsafe *const void)) {
                gone.push(it->first)
                continue
            }

            it->second.retain(
                fn (s: *const SureSite) |dead| -> bool {
                    return s->callee == &null
                        || !dead->has(unsafe (unwrap!(s->callee) as unsafe *const void))
                },
            )
        }

        for var i: usize = 0; i < gone.size(); ++i {
            self._sure_sites.erase(gone[i])
        }

        var shells = llvm::DenseSet<u64>()
        for var i: usize = 0; i < self._dropped.size(); ++i {
            var *e = self._dropped[i]
            if e->decl != &null && e->decl != e->primary && !e->is_explicit {
                shells.insert((if (e->decl != null) => (unwrap!(e->decl) as usize) else => (0 as usize)) as u64)
            }
        }

        var all: [*ConformanceRow]
        self._all_rows(&all)
        // A body a retracted file built goes with its tree: the next lowering
        // builds the row's again.
        for var i: usize = 0; i < all.size(); ++i {
            for var k: usize = 0; k < all[i]->bodies.size(); ++k {
                var *b? = all[i]->bodies[k]
                if b != &null && dead->has(unsafe (unwrap!(b) as unsafe *const void)) {
                    all[i]->bodies.clear()
                    all[i]->bodies_done = false
                    break
                }
            }
        }

        var rows = llvm::DenseSet<u64>()
        var grew = true
        while grew {
            grew = false
            for var i: usize = 0; i < all.size(); ++i {
                if rows.contains(all[i] as usize as u64) {
                    continue
                }

                if self._row_dead(all[i], dead, types, &shells, &rows) {
                    rows.insert(all[i] as usize as u64)
                    grew = true
                }
            }
        }

        if !rows.empty() {
            for var it = self._rows.begin(); it != self._rows.end(); ++it {
                self._rows_filter(&it->second, &rows)
            }

            for var it = self._rows_by_conformer.begin(); it != self._rows_by_conformer.end(); ++it {
                self._rows_filter(&it->second, &rows)
            }

            for var it = self._declared.begin(); it != self._declared.end(); ++it {
                self._rows_filter(&it->second, &rows)
            }

            for var i: usize = 0; i < self._order.size(); ++i {
                self._rows_filter(&self._order[i]->rows, &rows)
            }
        }

        // A declared list is keyed by the declaring declaration's address.
        var keys: [u64]
        for var it = self._declared.begin(); it != self._declared.end(); ++it {
            if dead->has(unsafe ((it->first as usize) as unsafe *const void))
                || shells.contains(it->first) {
                keys.push(it->first)
            }
        }

        for var i: usize = 0; i < keys.size(); ++i {
            self._declared.erase(keys[i])
        }

        for var i: usize = 0; i < all.size(); ++i {
            if rows.contains(all[i] as usize as u64) {
                self._dead_rows.push(all[i])
            }
        }

        if rows_only {
            return rows.size() as usize
        }

        var nrows = self._dead_rows.size()
        for var i: usize = 0; i < self._dead_rows.size(); ++i {
            var *r = self._dead_rows[i]
            r->iface_decl = &null
            r->declared   = &null
            r->hidden     = &null
            r->covered_by = &null
            r->clash      = &null
            r->witnesses  = FrozenList<*Decl?>::empty()
            r->reqs       = FrozenList<*Decl>::empty()
            r->assoc_rows = FrozenList<*ConformanceRow>::empty()
            r->bound_rows = FrozenList<*ConformanceRow>::empty()
            r->ok         = false
        }

        // The dropped entries and their nodes: unreachable, and what they
        // name is about to be freed.
        for var i: usize = 0; i < self._dropped.size(); ++i {
            var *e = self._dropped[i]
            if e->decl != &null && e->decl != e->primary && !e->is_explicit {
                unwrap!(e->decl)->lexical_dc  = &null
                unwrap!(e->decl)->semantic_dc = &null
            }

            e->primary     = &null
            e->pattern     = &null
            e->ambiguous_a = &null
            e->ambiguous_b = &null
            e->undecided   = &null
            e->via         = &null
            e->reached_by  = &null
            e->rows.clear()
            e->reached.clear()
            e->on_owners.clear()
            e->fill_reqs.clear()
            e->fill_req_fids.clear()
        }

        self._dropped.clear()
        self._dead_rows.clear()
        return nrows
    }

    /// The arena's blocks, into `out` under `label`.
    pub fn ranges_into(self, out: *kairo::AddrRanges, label: u32) {
        var lock = kairo::std::LockGuard(self._arena_mu)
        self._arena.ranges_into(out, label)
    }

    /// removes `dead` from the registry: the table, the node map,
    /// the worklist, and every surviving entry's links to them.
    ///
    /// For a live check that re-reads the files those entries
    /// name (Sema/Incremental/Retract.k). The entries and their
    /// nodes stay allocated in the registry's arena: an address
    /// handed out again could be met by a stale key.
    pub fn drop_entries(self, dead: *[*InstanceEntry]) {
        if self._frozen_now() {
            self._frozen_write("drop_entries")
        }

        if dead->is_empty() {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        var gone = llvm::DenseSet<u64>()
        for var i: usize = 0; i < dead->size(); ++i {
            self._dropped.push((*dead)[i])
            gone.insert((*dead)[i] as usize as u64)
            // Only its own node: a function template's entries share the
            // template's declaration, which may map to a kept entry.
            if (*dead)[i]->decl != &null {
                var nit = self._by_node.find(
                (if ((*dead)[i]->decl != null) => (unwrap!((*dead)[i]->decl) as usize) else => (0 as usize)) as u64,
                )

                if nit != self._by_node.end() && nit->second == (*dead)[i] {
                    self._by_node.erase(nit)
                }
            }
        }

        var kept: [*InstanceEntry]
        for var i: usize = 0; i < self._order.size(); ++i {
            var *e = self._order[i]
            if gone.contains(e as usize as u64) {
                continue
            }

            kept.push(e)
            if e->via != &null && gone.contains(unwrap!(e->via) as usize as u64) {
                e->via = &null
            }

            if e->reached_by != &null && gone.contains(unwrap!(e->reached_by) as usize as u64) {
                e->reached_by = &null
            }

            var r: [*InstanceEntry]
            for var k: usize = 0; k < e->reached.size(); ++k {
                if !gone.contains(e->reached[k] as usize as u64) {
                    r.push(e->reached[k])
                }
            }

            if r.size() != e->reached.size() {
                e->reached = std::move(r)
            }

            // What a kept shell's fill asked for: a dropped request is not
            // asked for again (rerequest would put it back on the worklist).
            var fq: [*InstanceEntry]
            var ff: [u32]
            for var k: usize = 0; k < e->fill_reqs.size(); ++k {
                if !gone.contains(e->fill_reqs[k] as usize as u64) {
                    fq.push(e->fill_reqs[k])
                    if k < e->fill_req_fids.size() {
                        ff.push(e->fill_req_fids[k])
                    }
                }
            }

            if fq.size() != e->fill_reqs.size() {
                e->fill_reqs     = std::move(fq)
                e->fill_req_fids = std::move(ff)
            }
        }

        self._order = kept
        for var it = self._table.begin(); it != self._table.end(); ++it {
            Self::_without(&it->second, &gone)
        }

        for var k: usize = 0; k < 6; ++k {
            for var it = self._pend[k].begin(); it != self._pend[k].end(); ++it {
                Self::_without(&it->second, &gone)
            }
        }

        for var it = self._formed_in.begin(); it != self._formed_in.end(); ++it {
            Self::_without(&it->second, &gone)
        }

        self._without_mixin_sites(&gone)
    }

    /// Takes out the places in the bodies of `l`, instances that are walked
    /// again.
    pub fn drop_mixin_sites(self, l: *[*InstanceEntry]) {
        if self._frozen_now() {
            self._frozen_write("drop_mixin_sites")
        }

        var lock = kairo::std::LockGuard(self._mu)
        var of   = llvm::DenseSet<u64>()
        for var i: usize = 0; i < l->size(); ++i {
            of.insert((*l)[i] as usize as u64)
        }

        self._without_mixin_sites(&of)
    }

    priv fn _without_mixin_sites(self, of: *llvm::DenseSet<u64>) {
        self._mixin_sites.retain(
            fn (s: *const MixinSite) |of| -> bool {
                return s->entry == &null || !of->contains(unwrap!(s->entry) as usize as u64)
            },
        )
    }

    /// `list` without the entries whose address is in `gone`.
    priv static fn _without(list: *[*InstanceEntry], gone: *llvm::DenseSet<u64>) {
        list->retain(
            fn (x: *const *InstanceEntry) |gone| -> bool {
                return !gone->contains(*x as usize as u64)
            },
        )
    }

    /// # Enumeration (M1 / EmitPlan)

    /// Every entry, in worklist (mint) order: deterministic, though not
    /// sorted: an output that must not move when an unrelated TU mints
    /// first (EmitPlan's tier 3, a golden dump) still sorts by its own key.
    pub fn collect(self, @inout out: [*InstanceEntry]) {
        var rlock = RegistryRead(self._read_mutex())
        for var i: usize = 0; i < self._order.size(); ++i {
            out.push(self._order[i])
        }
    }

    /// collect(), stopping at the first entry keyed after `rank`: the
    /// entries a one-thread run holds when the group of `rank` asks
    /// (`_order` is sorted by key). Past it are only later groups' mints,
    /// whose fronts may be running beside the caller. u64::MAX is collect().
    pub fn collect_upto(self, rank: u64, @inout out: [*InstanceEntry]) {
        var rlock = RegistryRead(self._read_mutex())
        for var i: usize = 0; i < self._order.size(); ++i {
            if self._order[i]->ord_rank > rank {
                break
            }

            out.push(self._order[i])
        }
    }

    fn size(self) -> usize {
        var rlock = RegistryRead(self._read_mutex())
        return self._order.size()
    }

    /// A use at `at` of `e`, which is live already: nothing to do in a
    /// run, and what a live check's re-check records (relive_log).
    pub fn note_reuse(self, e: *InstanceEntry?, at: SourceRange) {
        if self._frozen_now() {
            self._frozen_write("note_reuse")
        }

        if self.relive_log == &null || e == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        self.relive_log->push(e)
        self.relive_at->push(at)
    }

    /// Make `e` live at depth 1, used at `at` (`via` null), or one hop
    /// below live `via`, through the use `via_at` in its body. Once: the
    /// first need fixes the depth, the range and the hop. True when it was
    /// not live before.
    pub fn mark_live(self,
                     e:      *InstanceEntry?,
                     at:     SourceRange,
                     via:    *InstanceEntry?,
                     via_at: SourceRange) -> bool {
        if self._frozen_now() {
            self._frozen_write("mark_live")
        }

        if e == &null {
            return false
        }

        var lock = kairo::std::LockGuard(self._mu)
        if e->depth > 0 {
            // A live check asks which already-live entries a re-check
            // used, and from where (relive_log).
            if self.relive_log != &null {
                self.relive_log->push(e)
                self.relive_at->push(
                    if (via != &null) => (via->use_at) else => at,
                )
            }

            return false
        }

        e->use_at = at
        e->depth  = 1
        if via != &null {
            e->use_at = via->use_at
            e->depth  = via->depth + 1
            e->via    = via
            e->via_at = via_at
        }

        e->liveness = InstLiveness::Live
        self._check_live(e)
        // The sweeps over live entries see it from now on; a dependent
        // one they never act on.
        if !e->dep_args && e->primary != &null {
            self._queue(e, InstanceLatch::PanicChecked)
            self._queue(e, InstanceLatch::PanicDone)
            self._queue(e, InstanceLatch::ExtentChecked)
            // queued by the mint, again here for an entry a retraction
            // re-armed: its SC442E is at its first use
            self._queue(e, InstanceLatch::LayoutSwept)
        }

        return true
    }

    /// THE worklist's next batch (Compiler/Spec/Generics.md#m1-enumeration): every live entry whose reach
    /// is not walked yet, in mint order, appended to `out`. Walking a batch
    /// makes more entries live: minted at the end of the order, or older
    /// ones newly needed, and they come back on the next call, so draining
    /// until this yields nothing is the discovery fixpoint. Deterministic:
    /// liveness and the order are both functions of the input.
    pub fn drain(self, out: *[*InstanceEntry]) {
        if self._frozen_now() {
            self._frozen_write("drain")
        }

        if is_null_addr(out) {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        // A scan, not a cursor: an entry minted long ago (by T, by a losing
        // candidate) may become live only now, in a later TU.
        for var i: usize = 0; i < self._order.size(); ++i {
            var *e = self._order[i]
            self._check_live(e)
            if e->liveness == InstLiveness::Live {
                out->push(e)
            }
        }
    }

    pub fn set_checked(self, e: *InstanceEntry?) {
        if self._frozen_now() {
            self._frozen_write("set_checked")
        }

        if e == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        // Only from Live, as `checked` was only ever set on a live entry:
        // drain hands out Live ones, and _check_bounds runs on one mark_live
        // just made live.
        e->liveness = InstLiveness::Walked
        self._check_live(e)
    }

    /// Debug: the liveness byte and the chain length agree. Under the lock,
    /// or with nothing else in flight.
    priv fn _check_live(self, e: *InstanceEntry) {
        eval if !defined!(NDEBUG) {
            if (e->depth == 0) != (e->liveness == InstLiveness::Minted) {
                kairo::std::ice_fail(
                    r"InstantiationRegistry: an entry's liveness and depth disagree",
                )
            }
        }
    }

    /// # Internals

    priv fn _hash(self, primary: *Decl?, args: unsafe *[*Type]) -> u64 {
        var h = canon_hash_ptr(0, (if (primary != null) => (unsafe (unwrap!(primary) as unsafe *void)) else => &null))
        var n: usize = 0
        if args != &null {
            n = args->size()
        }

        h = canon_hash_u64(h, n as u64)
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_ptr(h, unsafe ((*args)[i] as unsafe *void))
        }

        // Top bit cleared: the mix reaches every u64, including the ~0 / ~0-1
        // DenseMap reserves for empty / tombstone (assert in debug, silent
        // corruption in release). The bucket compares args, so the extra
        // collision this folds in costs one comparison, never correctness.
        return h >> 1
    }

    priv fn _row_hash(self, conformer: *Type?, iface: *Type?) -> u64 {
        var h = canon_hash_ptr(0, unsafe (type_word(conformer) as unsafe *void))
        h = canon_hash_ptr(h, unsafe (type_word(iface) as unsafe *void))
        return h >> 1 // clear of DenseMap's reserved keys, as _hash.
    }

    priv fn _conformer_hash(self, conformer: *Type?) -> u64 {
        return canon_hash_ptr( // as _row_hash.
            0,
            unsafe (type_word(canon_unqual(conformer)) as unsafe *void),
        ) >> 1
    }

    /// Under the lock (either mode).
    priv fn _row_probe(self, conformer: *Type?, iface: *Type?) -> *ConformanceRow? {
        var it = self._rows.find(self._row_hash(conformer, iface))
        if it == self._rows.end() {
            return &null
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            var *r = it->second[i]
            if r->conformer == conformer && r->iface == iface {
                return r
            }
        }

        return &null
    }

    /// `args` keyed as the record type keys them (CanonicalTypeStore::key_args).
    priv fn _set_args(self,
                      primary: *Decl?,
                      args:    unsafe *[*Type],
                      scratch: unsafe *[*Type]) -> unsafe *[*Type] {
        var *ts? = self.types
        if ts == &null {
            return args
        }

        return ts->key_args(primary, args, scratch)
    }

    /// Under the lock (either mode).
    priv fn _probe(self, h: u64, primary: *Decl?, const args: [*Type]) -> *InstanceEntry? {
        var it = self._table.find(h)
        if it == self._table.end() {
            return &null
        }

        var *b = &it->second
        var n  = args.size()
        for var i: usize = 0; i < b->size(); ++i {
            var *e = (*b)[i]
            if e->primary != primary {
                continue
            }

            if e->args.size() != n {
                continue
            }

            var same = true
            for var j: usize = 0; j < n; ++j {
                if e->args[j] != (args)[j] {
                    same = false
                    break
                }
            }

            if same {
                return e
            }
        }

        return &null
    }

    priv fn _new_entry(self,
                       primary:     *Decl,
                       const args:  [*Type],
                       decl:        *Decl,
                       is_explicit: bool,
                       fid:         u32,
                       kr:          u64,
                       ks:          u64) -> *InstanceEntry {
        var e: *InstanceEntry = unsafe (self._cleanups.make<InstanceEntry>(
            &self._arena,
        ) as *InstanceEntry)
        e->primary     = primary
        e->decl        = decl
        e->is_explicit = is_explicit
        e->home_fid    = fid
        e->ord_rank    = kr
        e->ord_seq     = ks
        for var i: usize = 0; i < args.size(); ++i {
            e->args.push((args)[i])
        }

        e->dep_args = self._any_dependent(args)
        self._note_void(primary, args)
        if is_explicit {
            var unsafe **slot = unsafe &self._explicit[primary as usize as u64]
            if *slot == &null {
                var unsafe *v = self._explicit_arena.Allocate(1)
                __builtin_construct_at<[*InstanceEntry]>(
                    unsafe (v as unsafe *u8),
                )

                *slot = v
            }

            (*slot)->push(e)
        }

        // Every caller holds the lock: the worklist insert is the mint.
        self._insert_ordered(e)
        self._queue(e, InstanceLatch::LayoutSwept)
        self._record(e, fid)
        return e
    }

    /// `args` are `g`'s from its parameter `first` on, in a call that names
    /// no instance: the backend instantiates it, and void_uses must list it.
    pub fn note_void_args(self, g: *Decl?, const args: [*Type], first: usize = 0) {
        if g == &null {
            return
        }

        var any = false
        for var i: usize = 0; i < args.size(); ++i {
            any = any || InstantiationRegistry::_is_void(args[i])
        }

        if !any {
            return
        }

        if self._frozen_now() {
            self._frozen_write("note_void_args")
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._note_void(unwrap!(g), args, first)
    }

    /// Every (generic, argument index) some instance or call of the program
    /// gives `void`, appended to `of` and `at`.
    pub fn void_uses(self, @inout of: [*Decl], @inout at: [u32]) {
        var rlock = RegistryRead(self._read_mutex())
        for var i: usize = 0; i < self._void_of.size(); ++i {
            of.push(self._void_of[i])
            at.push(self._void_at[i])
        }
    }

    priv static fn _is_void(t: *Type?) -> bool {
        var *b? = dyn_cast_if_present<BuiltinType>(canon_unqual(t))
        return b != &null && b->builtin == BuiltinKind::Void
    }

    /// Under the lock.
    priv fn _note_void(self, g: *Decl, const args: [*Type], first: usize = 0) {
        for var i: usize = 0; i < args.size(); ++i {
            // Past 64 an index shares a key with the next declaration's.
            var at = first + i
            if at >= (64 as usize) || !InstantiationRegistry::_is_void(args[i]) {
                continue
            }

            if self._void_seen.insert(
                (g as usize as u64) * (64 as u64) + (at as u64),
            ).second {
                self._void_of.push(g)
                self._void_at.push(at as u32)
            }
        }
    }

    /// # Order
    ///
    /// The worklist and the homes must be the one-thread run's: the M1 walk
    /// drains in worklist order, EmitPlan writes an instance's explicit
    /// instantiation in its home, and the driver runs the typed checks of
    /// TUs that do not import each other side by side. So every request
    /// carries a key, (the requesting group's rank in import order, that
    /// group's request count), which orders requests exactly as a one-thread
    /// run makes them; the entry keeps the smallest key any request had, and
    /// the home that request named. A one-thread run's first request is the
    /// smallest key, so this changes nothing there.

    /// The key of a request from the calling thread. Under the lock.
    priv fn _mint_key(self, kr: *u64, ks: *u64) {
        var        r  = *sema_mint_rank()
        var unsafe *c = *sema_mint_counter()
        if r == u64::MAX || c == &null {
            self._floor_seq += 1
            *kr = self._floor_rank
            *ks = self._floor_seq
            return
        }

        *c += 1
        *kr = r
        *ks = *c
    }

    priv fn _key_less(ar: u64, as_: u64, br: u64, bs: u64) -> bool {
        if ar != br {
            return ar < br
        }

        return as_ < bs
    }

    /// A request for `e` that came earlier in the one-thread order than
    /// the one that minted it takes it over: its key, its home. Under the lock.
    priv fn _claim(self, e: *InstanceEntry, kr: u64, ks: u64, fid: u32) {
        self._record(e, fid)
        if !Self::_key_less(kr, ks, e->ord_rank, e->ord_seq) {
            return
        }

        var at = self._find_ordered(e)
        if at < self._order.size() {
            for var i: usize = at; i + 1 < self._order.size(); ++i {
                self._order[i] = self._order[i + 1]
            }

            self._order.pop()
        }

        e->ord_rank = kr
        e->ord_seq  = ks
        e->home_fid = fid
        self._insert_ordered(e)
    }

    /// Insert `e` at its key's place. Almost always the end: requests come
    /// in order but for the groups running beside each other.
    priv fn _insert_ordered(self, e: *InstanceEntry) {
        var hi        = self._order.size()
        var lo: usize = 0
        if hi == 0
            || !Self::_key_less(
                e->ord_rank,
                e->ord_seq,
                self._order[hi - 1]->ord_rank,
                self._order[hi - 1]->ord_seq,
            ) {
            e->seq = (hi as u32)
            self._order.push(e)
            return
        }

        while lo < hi {
            var mid = lo + (hi - lo) / 2
            var *m  = self._order[mid]
            if Self::_key_less(m->ord_rank, m->ord_seq, e->ord_rank, e->ord_seq) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        e->seq = (lo as u32)
        self._order.push(e)
        for var i: usize = self._order.size() - 1; i > lo; --i {
            self._order[i] = self._order[i - 1]
        }

        self._order[lo] = e
    }

    /// `e`'s index in the worklist, by its key; size() if absent.
    priv fn _find_ordered(self, e: *InstanceEntry) -> usize {
        var lo: usize = 0
        var hi        = self._order.size()
        while lo < hi {
            var mid = lo + (hi - lo) / 2
            var *m  = self._order[mid]
            if Self::_key_less(m->ord_rank, m->ord_seq, e->ord_rank, e->ord_seq) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        for var i: usize = lo; i < self._order.size(); ++i {
            if self._order[i] == e {
                return i
            }

            if Self::_key_less(
                e->ord_rank,
                e->ord_seq,
                self._order[i]->ord_rank,
                self._order[i]->ord_seq,
            ) {
                break
            }
        }

        return self._order.size()
    }

    /// A request made while this thread fills a foreign shell joins that
    /// fill's list (InstanceEntry::fill_reqs). Under the lock.
    priv fn _record(self, e: *InstanceEntry, fid: u32) {
        var unsafe *rec = *sema_fill_record()
        if rec == &null {
            return
        }

        var unsafe *shell = unsafe (rec as unsafe *InstanceEntry)
        shell->fill_reqs.push(e)
        shell->fill_req_fids.push(fid)
    }

    /// Mints from here on, outside any group's Sema, key after every
    /// group's so far (the driver, once an action's Sema is done).
    pub fn set_floor_rank(self, r: u64) {
        if self._frozen_now() {
            self._frozen_write("set_floor_rank")
        }

        var lock = kairo::std::LockGuard(self._mu)
        self._floor_rank = r
    }

    /// Ranks for one action's `n` groups, after every earlier action's:
    /// the registry is the build's, and a batch runs one action per input,
    /// in turn. Returns the base: the action's group g ranks
    /// ((base + g + 1) << 32), and its floor afterwards is
    /// ((base + n + 1) << 32), which the next action's ranks exceed.
    pub fn reserve_ranks(self, n: u64) -> u64 {
        if self._frozen_now() {
            self._frozen_write("reserve_ranks")
        }

        var lock = kairo::std::LockGuard(self._mu)
        var base = self._ranks_used
        self._ranks_used += n + 1
        return base
    }

    /// Record `at` in `fid` as where `e`'s panic set was formed, if no
    /// request earlier in the one-thread order has (PanicSets::note_formed;
    /// the register-cliff remark's anchor). `own`, the result of a function
    /// of a file whose remarks are shown, comes before every other former: a
    /// library that forms the same set is imported first and reports nothing.
    pub fn note_formed(self, e: *InstanceEntry?, fid: u32, at: SourceRange, own: bool) {
        if self._frozen_now() {
            self._frozen_write("note_formed")
        }

        if e == &null {
            return
        }

        var lock     = kairo::std::LockGuard(self._mu)
        var kr:  u64 = 0
        var ks:  u64 = 0
        self._mint_key(&kr, &ks)
        if !own {
            kr |= (1 as u64) << 62 // past every rank
        }

        if e->formed_fid != u32::MAX && !Self::_key_less(kr, ks, e->formed_rank, e->formed_seq) {
            return
        }

        e->formed_fid  = fid
        e->formed_at   = at
        e->formed_rank = kr
        e->formed_seq  = ks
        self._formed_in[fid as u64].push(e)
    }

    /// `e`'s panic_types, assigned once: `types` copied into the arena
    /// (PanicInstances, by the thread that claimed InstanceLatch::PanicDone).
    pub fn set_panic_types(self, e: *InstanceEntry?, types: *[*Type]) {
        if self._frozen_now() {
            self._frozen_write("set_panic_types")
        }

        if e == &null || types->size() == 0 {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        e->panic_types = self._freeze_vec<*Type>(types)
    }

    /// `e`'s deferred holes' types and names (InstanceEntry::fmt_types),
    /// assigned once, by the thread that claimed InstanceLatch::PanicDone.
    /// The lists are moved from.
    pub fn set_fmt_names(self, e: *InstanceEntry?, @inout types: [*Type], @inout names: [string]) {
        if self._frozen_now() {
            self._frozen_write("set_fmt_names")
        }

        if e == &null || types.is_empty() {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        e->fmt_types = self._freeze_vec<*Type>(&types)
        e->fmt_names.from_vec_owned(&names, &self._arena, &self._cleanups)
    }

    /// `e`'s wrapped fields and their offsets (InstanceEntry::zst_fields),
    /// by the thread that claims its InstanceLatch::LayoutSwept.
    pub fn set_zst_offsets(self,
                           e:             *InstanceEntry,
                           @inout fields: [*FieldDecl],
                           @inout offs:   [u64]) {
        if self._frozen_now() {
            self._frozen_write("set_zst_offsets")
        }

        if fields.is_empty() {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        e->zst_fields  = self._freeze_vec<*FieldDecl>(&fields)
        e->zst_offsets = self._freeze_vec<u64>(&offs)
    }

    /// `e`'s type-id facts (EnumLayoutQuery::sweep), set once: every TU's
    /// sweep reaches every instance, two of them at once on pool workers,
    /// and the first one's are kept. The lists are moved from; returns
    /// whether they were the ones kept.
    pub fn set_type_ids(self,
                        e:            *InstanceEntry,
                        @inout ids:   [u32],
                        @inout keys:  [u64],
                        @inout names: [string]) -> bool {
        if self._frozen_now() {
            self._frozen_write("set_type_ids")
        }

        var lock = kairo::std::LockGuard(self._mu)
        if e->type_ids.size() != 0 || ids.is_empty() {
            return false
        }

        e->type_ids  = self._freeze_vec<u32>(&ids)
        e->type_keys = self._freeze_vec<u64>(&keys)
        e->type_names.from_vec_owned(&names, &self._arena, &self._cleanups)
        return true
    }

    /// The calling thread is about to fill `shell`'s entry `e`: start
    /// recording its requests. Returns what end_fill restores.
    pub fn begin_fill(self, e: *InstanceEntry?, fid: i64, alt: unsafe *void) -> unsafe *void {
        if self._frozen_now() {
            self._frozen_write("begin_fill")
        }

        var unsafe **slot = sema_fill_record()
        var unsafe *prev  = *slot
        if e == &null {
            return prev
        }

        var lock = kairo::std::LockGuard(self._mu)
        e->fill_rank     = *sema_mint_rank()
        e->fill_fid      = fid
        e->fill_alt      = alt
        e->fill_used_alt = false
        e->fill_reqs.clear()
        e->fill_req_fids.clear()
        *slot = unsafe (e as unsafe *void)
        return prev
    }

    /// A nested fill's requests are the outer fill's too: a re-request of
    /// the outer one must make them all, as the outer fill did.
    pub fn end_fill(self, e: *InstanceEntry?, prev: unsafe *void) {
        if self._frozen_now() {
            self._frozen_write("end_fill")
        }

        *sema_fill_record() = prev
        if e == &null || prev == &null {
            return
        }

        var        lock   = kairo::std::LockGuard(self._mu)
        var unsafe *outer = unsafe (prev as unsafe *InstanceEntry)
        for var i: usize = 0; i < e->fill_reqs.size(); ++i {
            outer->fill_reqs.push(e->fill_reqs[i])
            outer->fill_req_fids.push(e->fill_req_fids[i])
        }
    }

    /// `e`'s shell is filled already, by a TU later in the one-thread order
    /// than the caller: make the requests that fill made, as the caller's
    /// own fill would have, so their homes and order are the caller's. A
    /// no-op for any later caller.
    pub fn rerequest(self, e: *InstanceEntry?, fid: i64, alt: unsafe *void) {
        if self._frozen_now() {
            self._frozen_write("rerequest")
        }

        if e == &null {
            return
        }

        var r = *sema_mint_rank()
        if r == u64::MAX || r >= e->fill_rank {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        if r >= e->fill_rank {
            return
        }

        // Filled through the filler's own set: a demander with another set
        // would not have filled it this way (ForeignInstantiate::_fill_locked
        // retries in the demander's set), so its requests are not this one's.
        if e->fill_used_alt && e->fill_alt != alt {
            return
        }

        // A request that named the old demander (`home`, ForeignInstantiate)
        // names this one; one that named a header TU (TypeImport) still does.
        var old_fid = e->fill_fid
        e->fill_rank = r
        e->fill_fid  = fid
        var reqs: [*InstanceEntry] = e->fill_reqs.copy()
        var fids: [u32]            = e->fill_req_fids.copy()
        for var i: usize = 0; i < reqs.size(); ++i {
            var kr: u64 = 0
            var ks: u64 = 0
            self._mint_key(&kr, &ks)
            var f = fids[i]
            if old_fid >= 0 && fid >= 0 && (f as i64) == old_fid {
                f = (fid as u32)
            }

            self._claim(reqs[i], kr, ks, f)
        }
    }

    priv fn <T> _alloc(self) -> unsafe *T {
        return self._cleanups.make<T>(&self._arena)
    }

    /// Everything a shell has in common, whatever its kind. The node's names
    /// are the PRIMARY's tokens: same TU, same imm space, so ctx_of() and every
    /// renderer land in the right interner.
    // TODO(DUCK-GENERIC): T uses dc_decls, generic_params, init_annotations, init_dc, init_redecl, foreign_fill, instantiated_from, is_implicit, is_this_definition, kind, lexical_dc, name, ... (17). Stage 0 was duck-typed; bound it or keep `: type`.
    priv fn <T: type> _shell(self,
                             n:    *T,
                             p:    *T,
                             kind: DeclKind,
                             dck:  DeclContextKind,
                             ctx:  *ASTContext) {
        n->kind  = kind
        n->range = p->range
        n->name  = p->name
        n->init_annotations(&self._arena)
        n->init_dc(dck, ctx, p->semantic_dc, n)
        n->dc_decls.set_allocator(&self._arena, DC_DECLS_SLAB) // NOT the fid's ast_alloc (see file header).
        n->init_redecl()
        n->is_this_definition = true           // a definition-in-waiting; M2 fills it.
        n->is_implicit        = true
        n->lexical_dc         = p->semantic_dc
        n->semantic_dc        = p->semantic_dc
        n->generic_params.from_raw(
            unsafe (&null as unsafe *(*GenericParamDecl)),
            0,
        )

        n->spec_args.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        n->requires_clause   = &null
        n->spec_kind         = SpecKind::Instantiated
        n->instantiated_from = p
        n->foreign_fill      = 0 // ForeignFill::Shell: only ForeignInstantiate moves it.
    }

    /// The implicit node: the primary's DeclKind, empty body. Only the kinds
    /// that carry generic params exist here; an Interface instance is a
    /// conformance target, not a body, but it still needs an identity.
    priv fn _new_instance(self, primary: *Decl, ctx: *ASTContext) -> *Decl? {
        if isa<ClassDecl>(primary) {
            var        *p = cast<ClassDecl>(primary)
            var unsafe *n = self._alloc<ClassDecl>()
            self._shell<ClassDecl>(
                unsafe (n as *ClassDecl),
                p,
                DeclKind::ClassDecl,
                DeclContextKind::Class,
                ctx,
            )

            n->fields.from_raw(unsafe (&null as unsafe *(*FieldDecl)), 0)
            n->methods.from_raw(unsafe (&null as unsafe *(*FunctionDecl)), 0)

            n->derives_list.from_raw(&null, 0)
            n->implements.from_raw(&null, 0)
            n->is_final    = p->is_final
            n->is_abstract = p->is_abstract
            return unsafe (n as *ClassDecl)
        }

        if isa<StructDecl>(primary) {
            var        *p = cast<StructDecl>(primary)
            var unsafe *n = self._alloc<StructDecl>()
            self._shell<StructDecl>(
                unsafe (n as *StructDecl),
                p,
                DeclKind::StructDecl,
                DeclContextKind::Struct,
                ctx,
            )

            n->fields.from_raw(unsafe (&null as unsafe *(*FieldDecl)), 0)
            n->methods.from_raw(unsafe (&null as unsafe *(*FunctionDecl)), 0)

            n->implements.from_raw(&null, 0)
            return unsafe (n as *StructDecl)
        }

        if isa<UnionDecl>(primary) {
            var        *p = cast<UnionDecl>(primary)
            var unsafe *n = self._alloc<UnionDecl>()
            self._shell<UnionDecl>(
                unsafe (n as *UnionDecl),
                p,
                DeclKind::UnionDecl,
                DeclContextKind::Union,
                ctx,
            )

            n->fields.from_raw(unsafe (&null as unsafe *(*FieldDecl)), 0)
            n->methods.from_raw(unsafe (&null as unsafe *(*FunctionDecl)), 0)

            n->implements.from_raw(&null, 0)
            n->is_anonymous = p->is_anonymous
            return unsafe (n as *UnionDecl)
        }

        if isa<EnumDecl>(primary) {
            var        *p = cast<EnumDecl>(primary)
            var unsafe *n = self._alloc<EnumDecl>()
            self._shell<EnumDecl>(
                unsafe (n as *EnumDecl),
                p,
                DeclKind::EnumDecl,
                DeclContextKind::Enum,
                ctx,
            )

            n->variants.from_raw(
                unsafe (&null as unsafe *(*EnumVariantDecl)),
                0,
            )

            n->underlying = p->underlying
            n->backing    = p->backing
            n->is_adt     = p->is_adt
            n->is_open    = p->is_open
            return unsafe (n as *EnumDecl)
        }

        if isa<InterfaceDecl>(primary) {
            var        *p = cast<InterfaceDecl>(primary)
            var unsafe *n = self._alloc<InterfaceDecl>()
            self._shell<InterfaceDecl>(
                unsafe (n as *InterfaceDecl),
                p,
                DeclKind::InterfaceDecl,
                DeclContextKind::Interface,
                ctx,
            )

            n->methods.from_raw(unsafe (&null as unsafe *(*FunctionDecl)), 0)

            n->derives_list.from_raw(&null, 0)
            return unsafe (n as *InterfaceDecl)
        }

        // A FUNCTION instance is the primary itself. The shell nodes above
        // exist so a member lookup on `Vec<i32>` has a table to walk; a
        // function instance has no table and nothing looks a name up inside
        // one, so minting an empty FunctionDecl would only create a second
        // identity for the same entity. EmitPlan/M1 read the entry's args to
        // write the explicit instantiation and never the node's body.
        if isa<FunctionDecl>(primary) {
            return primary
        }

        return &null
    }
}

/// # Test

/// Probes alive: built minus destroyed. Test() only.
var g_heap_owner_probes: i64 = 0

/// A HeapOwner whose destructor counts: run() must destroy each one make()
/// built, once.
class HeapOwnerProbe derives HeapOwner {
    var s: string = ""

    fn HeapOwnerProbe(self) {
        g_heap_owner_probes += 1
    }

    fn op finally (self) {
        g_heap_owner_probes -= 1
    }
}

/// Every node type and registry entry that owns heap memory, built the way
/// the arenas build them (ArenaCleanups::make), registers one destructor
/// entry; a type that owns nothing registers none; run() destroys each
/// registered object once. Each owning member holds a string or list past
/// any inline buffer, so a leak checker run over kunit sees one left
/// behind.
pub fn Test() -> i32 {
    var failed = 0
    var check = fn (what: string, ok: bool) -> i32 {
        if ok {
            return 0
        }

        io::println(f"ArenaHeapOwners: {what}")
        return 1
    }

    var arena = ArenaAllocator(4096)
    var cl    = ArenaCleanups()
    var text  = "a spelling long enough to need a heap buffer of its own"

    var *f = unsafe (cl.make<FunctionDecl>(&arena) as *FunctionDecl)
    f->usr                 = text.copy()
    f->cxx_spelling        = text.copy()
    f->cxx_return_spelling = text.copy()
    f->ffi_tag_keyword     = text.copy()
    failed += check("a FunctionDecl registers its destructor", cl.size() == 1)

    var spells: [string]
    spells.push(text.copy())
    f->cxx_param_spellings.from_vec_owned(&spells, &arena, &cl)
    failed += check("its frozen spellings register one entry", cl.size() == 2)

    var *v = unsafe (cl.make<VariableDecl>(&arena) as *VariableDecl)
    v->usr = text.copy()
    var *st = unsafe (cl.make<StructDecl>(&arena) as *StructDecl)
    st->cxx_spelling = text.copy()
    var *c = unsafe (cl.make<ClassDecl>(&arena) as *ClassDecl)
    c->ffi_tag_keyword = text.copy()
    var *i = unsafe (cl.make<InterfaceDecl>(&arena) as *InterfaceDecl)
    i->usr = text.copy()
    var *en = unsafe (cl.make<EnumDecl>(&arena) as *EnumDecl)
    en->usr = text.copy()
    var *u = unsafe (cl.make<UnionDecl>(&arena) as *UnionDecl)
    u->usr = text.copy()
    var *ta = unsafe (cl.make<TypeAliasDecl>(&arena) as *TypeAliasDecl)
    ta->cxx_spelling = text.copy()
    var *im = unsafe (cl.make<ImportDecl>(&arena) as *ImportDecl)
    im->usr = text.copy()
    for var k: u32 = 0; k < 64; ++k {
        im->ffi_closure_fids.push(k)
    }

    cl.make<ModuleDecl>(&arena)
    failed += check(
        "every FFILinkage decl, ImportDecl and ModuleDecl registers its destructor",
        cl.size() == 11,
    )

    var *e = unsafe (cl.make<InstanceEntry>(&arena) as *InstanceEntry)
    var *r = unsafe (cl.make<ConformanceRow>(&arena) as *ConformanceRow)
    for var k: u32 = 0; k < 64; ++k {
        e->fill_req_fids.push(k)
        e->verdict_v.push(k as i64)
        r->seen_by.push(k)
    }

    failed += check(
        "an InstanceEntry and a ConformanceRow register their destructors",
        cl.size() == 13,
    )

    cl.make<ParamDecl>(&arena)
    cl.make<FieldDecl>(&arena)
    cl.make<GenericParamDecl>(&arena)
    cl.make<BinaryOperatorExpr>(&arena)
    cl.make<PointerType>(&arena)
    failed += check(
        "a node that owns nothing registers nothing",
        cl.size() == 13,
    )

    var before = g_heap_owner_probes
    cl.make<HeapOwnerProbe>(&arena)
    cl.make<HeapOwnerProbe>(&arena)
    cl.make<HeapOwnerProbe>(&arena)
    failed += check(
        "make builds a HeapOwner once and registers it",
        g_heap_owner_probes == before + 3 && cl.size() == 16,
    )

    cl.run()
    failed += check(
        "run() destroys every registered object once",
        g_heap_owner_probes == before && cl.size() == 0,
    )

    cl.run()
    failed += check(
        "a second run() destroys nothing",
        g_heap_owner_probes == before,
    )

    return failed
}
