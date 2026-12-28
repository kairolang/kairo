/// --- The Kairo Project --------------------- Sema/Check/Conformance.k --- ///
///
/// Interface conformance at the instantiation site, and the
/// conformance table it fills.
///
///   \detail
///     Compiler/Spec/Generics.md#partial-selection, "The conformance table". Wherever a generic's
///     `P impl I` bound meets a concrete argument X, `conforms(X, I)` finds
///     the ROW: for each of I's own requirements, the decl on X that
///     implements it: an own or inherited member, an extension member, an
///     imported C++ member, whatever member lookup on X finds. The rows go
///     on the instance (`InstanceEntry::rows`, bound order, then each bound
///     interface's `derives` closure), which is the whole input of EmitPlan's
///     witness-specialization edge (Compiler/Spec/Witnesses.md#emission).
///
///     A requirement matches a candidate on the requirement's signature as
///     the conformer sees it: `Self` replaced by X (Deduction::replace_self),
///     the interface's own parameters by the bound's arguments. Exact, on
///     canonicals: the same receiver constness, the same parameter count,
///     modes and types, the same return type. Exact because the witness
///     forwards to the decl the row names and must reach the same one in
///     every TU (Compiler/Spec/Witnesses.md#the-c-shape); a looser match is a different design.
///     A constructor requirement is the exception to looking up by name:
///     X's own constructors are, named after X (_ctor_implementation).
///
///     A row is shared build-wide (the registry's table): a row TU A found
///     is the one every TU holding the same instance reads, and an
///     instance's rows are the union over every TU that checked it (Compiler/Spec/Generics.md
///     D7), so every TU's C++ carries the same ones. Which rows a TU's own
///     checks may USE is a per-TU filter, the extension-visibility rule: a
///     row whose extension members are outside the TU's extension-visible
///     set (its imports and what they re-export) is not this TU's (`_usable`; ConformanceRow::seen_by), and a use
///     here is checked against what this TU sees, even of an instance
///     another TU made live first (`_recheck`). The row is
///     STRUCTURAL, found at this use, or DECLARED, found at the `impl`
///     declaration (`class X impl I`, `extend X impl I`) and recorded
///     under it for EmitPlan (visit_decl). A generic declared conformance
///     is one row over the declaring decl's own parameters, and a concrete
///     row it covers says so (_covering). The impl-only rule and extension
///     visibility are this pass's too and are not built yet: a declared row
///     that does not hold is not reported.
///
///   Phase: CHECK, after ExprTyper (it reads every call's registered
///   instance).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ----------------------------------------------------------------- ///

ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    GuardKind,
    InstanceEntry,
    InstanceLatch,
    PartialOracle,
    PartialPredValue,
    PartialQuestions,
    SiteGuard,
    SureSite,
}
import AST::Context::SymbolTable::DeclName
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_bases,
    decl_cxx_spelling,
    decl_enclosing_extension,
    decl_extension_of,
    decl_fields,
    decl_generic_params,
    decl_implements,
    decl_is_ctor_requirement,
    decl_is_imported,
    decl_is_instance,
    decl_is_requirement,
    decl_methods,
    decl_name_tok,
    decl_pattern,
    decl_requires_clause,
    misplaced_pack,
    param_is_plain_value,
    param_type_pack_param,
    payload_enum_of,
    plain_enum_of,
    visibility_decl,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    element_base,
    lane_query_of,
    lane_query_value,
}
import AST::Kind::ExprKind::ExprKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    AllocNames,
    GlobalAllocFn,
    LowerTargets,
    WellKnownType,
    is_atomic_helper,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    QUAL_CONST,
    RecordType,
    canon_unqual,
    is_c_character,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    AlignOfExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ConstraintExpr,
    IfExpr,
    InitField,
    ListLiteralExpr,
    PackExpansionExpr,
    ParenExpr,
    SizeOfExpr,
    SubscriptExpr,
    TypeCastExpr,
    TypeTraitExpr,
    TypeTraitKind,
    UnaryOperatorExpr,
    ValueForm,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    GenericParamType,
    NullableType,
    PointerType,
    TypeExpr,
}
import AST::OperatorFacts::{
    OperatorFacts,
    op_decl_name,
}
import AST::ParamMode::{
    ParamMode,
    param_mode_prefix,
}
import AST::VisibilityFacts::{
    decl_in_library,
    default_visibility_of,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::AtomicType::AtomicTypes
import Sema::Check::Attribute::decl_is_unavailable
import Sema::Check::ClassLifecycle::{
    LifecycleCategory,
    LifecycleFailure,
    LifecycleTri,
    any_drops,
    cannot_copy,
    cannot_move,
    copy_only_record,
    lifecycle_of,
}
import Sema::Check::ConstEval::ConstEval
import Sema::Check::ControlFlowAnalysis::FallThrough
import Sema::Check::Destructible::DestructibleCheck
import Sema::Check::EffectPropagation::{
    PanicKnown,
    panic_base_at,
    panic_beyond,
}
import Sema::Check::ValueSlot::ValueSlot
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::MemberLookup::{
    MemberLookup,
    extension_visible,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    OpenMark,
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::AtomicMethod::{
    atomic_move_error,
    atomic_object,
}
import Sema::Type::Conversion::{
    Conversion,
    ImplicitRank,
}
import Sema::Type::LaneRules::lane_index_node
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    conjuncts,
    constraint_conjuncts,
}
import Support::Ascii::utf8_floor
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Support::Tuning::CLAUSE_NORMAL_MAX
import Token::TokenKind::TokenKind

/// What the operator node `e` resolved to: the operator, null for a builtin
/// one, and the instance of it when it is generic (OperatorTyping::_record,
/// MemberTyping, CastTyping's `op as` of a generic extension).
priv struct _OpUse {
    var callee: *Decl?          = null
    var inst:   *InstanceEntry? = null
}

priv fn _op_use(e: *Expr) -> _OpUse {
    match e->kind {
        case ExprKind::TypeCastExpr {
            var *x = cast<TypeCastExpr>(e)
            return _OpUse { callee: x->resolved_op, inst: x->op_instance }
        } case ExprKind::BinaryOperatorExpr {
            var *x = cast<BinaryOperatorExpr>(e)
            return _OpUse { callee: x->resolved_op, inst: x->op_instance }
        } case ExprKind::UnaryOperatorExpr {
            var *x = cast<UnaryOperatorExpr>(e)
            return _OpUse { callee: x->resolved_op, inst: x->op_instance }
        } case ExprKind::AssignOperatorExpr {
            var *x = cast<AssignOperatorExpr>(e)
            return _OpUse { callee: x->resolved_op, inst: x->op_instance }
        } case ExprKind::SubscriptExpr {
            var *x = cast<SubscriptExpr>(e)
            return _OpUse { callee: x->resolved_op, inst: x->op_instance }
        } default {
            return _OpUse { }
        }
    }
}

/// A field of the record type `of` a generic body builds, and the value it
/// gives it: with `forms` beside it (InitField::forms), or in one choice of them
/// all once FieldForm ran (IfExpr::field_of).
priv struct _FieldChoice {
    var of:    *Type?                = null
    var field: *Decl?                = null
    var value: *Expr?                = null
    var forms: FrozenList<ValueForm>
}

/// The dependent uses in a generic body that name instances of their own
/// once the body's parameters are known: calls whose callee's arguments are
/// still dependent (CallExpr::dep_args), operators the same
/// (BinaryOperatorExpr::op_dep_args), and dependent record types. Calls and
/// operators that name their instance outright too: a member template's body still reaches
/// more on a receiver the parameters decide (ConformanceChecking::_use_on).
/// So do those of an interface's requirement, which run the member of the type
/// the instance binds (ConformanceChecking::_conforming_member).
/// Collected, not checked: ConformanceChecking substitutes and checks them
/// per instance of the enclosing generic.
pub class _NestedUses derives RecursiveASTVisitor<_NestedUses> {
    /// Fields whose value an instance works out in the number type the field has
    /// there. None of it is in the lists here: ConformanceChecking::_settle
    /// walks the value the instance takes.
    pub var choices: [_FieldChoice]
    /// Under a value of _settle, one that no root walk looked at: every type
    /// is collected, and each instance named outright, with its place.
    pub var alone:    bool             = false
    pub var alone_of: [*InstanceEntry]
    pub var alone_at: [SourceRange]
    pub var calls:    [*CallExpr]
    pub var ops:      [*Expr]                  ///< of any kind _op_use reads.
    /// Members of a function type: a static member template read as a value
    /// among them (ConformanceChecking::_fn_value_instance).
    pub var fn_values: [*Expr]
    /// Calls of an atomic's methods, which name no instance.
    pub var atomics: [*CallExpr]
    /// Comparisons made through a bound, whose operator is the instance's.
    pub var bound_cmps: [*BinaryOperatorExpr]
    pub var types:      [*Type]
    /// Parallel to `types`: where each was found, the hop note's place.
    pub var type_at: [SourceRange]
    /// Every `T impl I` asked as a value, met or not: those of an `eval if`
    /// in either form, and those of any other expression. Each is the concept
    /// in C++. A `requires` clause asks at the use and has none here.
    pub var tests: [*ConstraintExpr]
    /// Each outermost `eval if`, whose branches are not in the lists above.
    pub var ifs: [*Statements::ConditionalStmt]
    /// Collect `tests` alone, those of nested branches included: a branch
    /// nobody can say is taken.
    pub var  tests_only: bool   = false
    priv var _clause:    *Expr? = null
    fn _NestedUses(self) { }

    fn visit_expr(self, e: *Expr) -> bool {
        if is_null_addr(e) || e->is_poisoned() {
            return true
        }

        if isa<ConstraintExpr>(e) && !cast<ConstraintExpr>(e)->is_derives() {
            if self._clause == &null || !self._clause->range.contains(e->range.start) {
                self.tests.push(cast<ConstraintExpr>(e))
            }
        }

        if self.tests_only {
            return true
        }

        if e->type_ != &null && (self.alone || unwrap!(e->type_)->is_dependent()) {
            self.types.push(unwrap!(e->type_))
            self.type_at.push(e->range)
        }

        var called = _op_use(e)
        if self.alone {
            var *c? = dyn_cast<CallExpr>(e)
            var *i? = if (c != &null) => (c->instance) else => called.inst
            if i != &null {
                self.alone_of.push(unwrap!(i))
                self.alone_at.push(e->range)
            }
        }

        if called.inst != &null || decl_is_requirement(called.callee) {
            self.ops.push(e)
        }

        if e->kind == ExprKind::BinaryOperatorExpr {
            var *b = cast<BinaryOperatorExpr>(e)
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                b->resolved_op,
            )

            if b->op_dep_args.size() > 0 && called.inst == &null && !decl_is_requirement(f) {
                self.ops.push(b)
            }

            if decl_is_requirement(f) && OperatorFacts::compares(OperatorFacts::op_kind(f)) {
                self.bound_cmps.push(b)
            }

            return true
        }

        if e->kind == ExprKind::ChainExpr && e->type_ != &null {
            var *t? = canon_unqual(unwrap!(e->type_)->canonical)
            if t != &null && t->kind == TypeKind::FunctionPointerType {
                self.fn_values.push(e)
            }
        }

        if e->kind != ExprKind::CallExpr {
            return true
        }

        var *c = cast<CallExpr>(e)
        if c->dep_args.size() > 0 || c->instance != &null || decl_is_requirement(callee_decl(c)) {
            self.calls.push(c)
        }

        if is_atomic_helper(c->helper_call) {
            self.atomics.push(c)
        }

        return true
    }

    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        var *outer? = self._clause
        self._clause = n->requires_clause
        var *r = RecursiveASTVisitor<_NestedUses>::traverse_function_decl(
            self,
            n,
        )

        self._clause = outer
        return r
    }

    fn traverse_init_field(self, n: *Expr, f: *InitField) {
        if f->value == &null {
            return
        }

        if f->forms.is_empty() || self.tests_only || n->type_ == &null {
            self.dispatch_expr(f->value)
            return
        }

        self.choices.push(
            _FieldChoice { of: n->type_, field: f->field_decl, value: f->value, forms: f->forms },
        )
    }

    fn traverse_if_expr(self, n: *IfExpr) -> *IfExpr {
        if n->field_of == &null || self.tests_only {
            return RecursiveASTVisitor<_NestedUses>::traverse_if_expr(self, n)
        }

        self.choices.push(
            _FieldChoice { of: n->field_of, field: n->field, value: n },
        )

        return n
    }

    fn visit_type(self, t: *Type) -> bool {
        if !self.tests_only && !is_null_addr(t) && t->is_dependent() {
            self.types.push(t)
            self.type_at.push(t->range)
        }

        return true
    }

    /// An `eval if` still in a generic body is C++ `if constexpr`: each
    /// instance instantiates only the branch it takes ([stmt.if]/2), and
    /// that branch may be invalid for the other instances
    /// (`__builtin_bitcast<u64, T>` under `__builtin_size_of<T>() == 8`).
    /// What a branch names is therefore not reached from the instance: an
    /// explicit instantiation of it would instantiate it for every instance.
    /// Clang instantiates what the taken branch uses implicitly, from the
    /// template definitions every TU that uses the instance holds. Only the
    /// conditions are walked. The statement is kept in `ifs`: what the taken
    /// branch asks of a conformance is still the instance's to carry
    /// (ConformanceChecking::_ask_tests).
    fn traverse_conditional_stmt(self,
                                 n: *Statements::ConditionalStmt) -> *Statements::ConditionalStmt {
        if is_null_addr(n) || !n->is_eval {
            return RecursiveASTVisitor<_NestedUses>::traverse_conditional_stmt(
                self,
                n,
            )
        }

        if !self.tests_only {
            self.ifs.push(n)
        }

        var *c = n
        while !is_null_addr(c) {
            if !is_null_addr(c->cond) {
                self.dispatch_expr(c->cond)
            }

            if self.tests_only {
                self.traverse_block(c->then_)
            }

            if c->else_ == &null || !isa_and_present<Statements::ConditionalStmt>(c->else_) {
                if self.tests_only && c->else_ != &null {
                    self.dispatch_stmt(c->else_)
                }

                break
            }

            c = cast<Statements::ConditionalStmt>(unwrap!(c->else_))
        }

        return n
    }
}

/// The `eval if`s of a body, each `else if` link its own.
class _EvalIfScan derives RecursiveASTVisitor<_EvalIfScan> {
    pub var ifs: [*Statements::ConditionalStmt]

    fn _EvalIfScan(self) { }

    fn visit_conditional_stmt(self, n: *Statements::ConditionalStmt) -> bool {
        if n->is_eval {
            self.ifs.push(n)
        }

        return true
    }
}

/// A requires-clause predicate known false, and the type whose missing
/// copy made it so, when one predicate names it (else null).
pub struct PredFalse {
    pub var known:   bool   = false
    pub var blocker: *Type? = null
}

/// ConformanceChecking::clause_false: the first conjunct of a `requires`
/// clause known false under a deduction (`part`), and why, in words.
/// One atomic constraint of a `requires` clause in normal form
/// ([temp.constr.normal]), as ConformanceChecking::more_constrained compares
/// them. `P impl I` with a concrete `I` is identified by what it tests, as
/// the concept `I_c<P>` it is emitted as is: P by its position in the
/// candidate's own parameter list (`param`), or by the parameter itself
/// when it is another declaration's (`gp`, a class's). `P derives B` with a
/// concrete `B` likewise, as the concept `__kairo_derives<P, B>` it is
/// emitted as. Every other atom, a negation, a value predicate or a
/// dependent bound, is identified by where it is written (`expr`), as C++
/// identifies an atomic constraint that is not a concept-id by its
/// appearance in the source.
/// ClauseAtom::param of an extension's parameter: its index past this, so
/// it meets no parameter of the member's own.
eval EXT_PARAM_BASE: u32 = 0x10000

/// How many instances _ask_tests follows for one: a generic that names ever
/// larger instances of itself has no last one.
eval ASKED_MAX: usize = 256

struct ClauseAtom {
    pub var param: u32    = 0
    pub var gp:    *Decl? = null
    pub var iface: *Type? = null
    pub var expr:  *Expr? = null
    /// `iface` is the base of a `P derives B` atom, which the head spells
    /// as one concept for every overload (Speller::derives_text).
    pub var is_derives: bool = false
}

pub struct ClauseFalse {
    pub var known: bool   = false
    pub var part:  *Expr? = null
    pub var why:   string = ""
}

/// ConformanceChecking::dropped_copy: the record's `@copy` constructor an
/// instance loses to its `requires` (null when the instance keeps its
/// copy), and the type argument that cannot be copied (null when no
/// predicate names one).
pub struct DroppedCopy {
    pub var ctor:    *Declarations::FunctionDecl? = null
    pub var element: *Type?                       = null
}

/// A `P impl I` conjunct of a member's clause that an instance's argument
/// for P does not meet (ConformanceChecking::_impl_blocker).
struct ImplBlocker {
    pub var bound: *ConstraintExpr? = null
    pub var x:     *Type?           = null
    pub var iface: *Type?           = null
    /// The rows of the conjuncts that hold, for the instance the member
    /// is emitted with.
    pub var rows: [*ConformanceRow]
}

/// Whether a member `f` of a bounded `extend` block does not exist for a
/// receiver of type `receiver`: the test overload resolution makes of an
/// extension member's candidacy. The block's parameters are bound from the
/// receiver (Deduction::bind_from_extension; a receiver the block's target
/// does not match fails), then its clause is asked
/// (ConformanceChecking::extension_clause_false). A clause that cannot be
/// decided, as for a dependent receiver, does not fail. False for a member
/// of no extension or of one without bounds.
pub fn extension_bounds_fail(sc:       *SemaContext,
                             f:        *Declarations::FunctionDecl?,
                             receiver: *Type?) -> bool {
    if f == &null || receiver == &null {
        return false
    }

    var ded = Deduction(sc, &null)
    if !ded.bind_from_extension(f, receiver) {
        return true
    }

    var cc = ConformanceChecking(sc)
    return cc.extension_clause_false(f, &ded).known
}

/// Sema's PartialOracle: a conformance conjunct of a partial
/// specialization's clause, decided by the table the bounds are decided
/// by (ConformanceChecking::partial_conjunct), or a `sizeof` / `alignof`
/// in it (ConformanceChecking::partial_measure). One per Sema, bound to
/// its SemaContext, which holds it as `partial_oracle`.
pub class PartialConformance derives PartialOracle {
    priv var _sc: *SemaContext? = null

    pub fn PartialConformance(self) { }

    pub fn bind(self, sc: *SemaContext) {
        self._sc = sc
    }

    pub override fn answer(self, spec: *Decl, at: *Expr, binds: *[*Type?]) -> i64 {
        var *sc? = self._sc
        if sc == &null {
            return -1
        }

        return ConformanceChecking(sc).partial_answer(spec, at, *binds)
    }
}

/// A member-template instance whose body is to be walked on one receiver
/// (ConformanceChecking::_use_on).
priv class _OwnerUse {
    pub var e:    *InstanceEntry? = null
    pub var at:   usize           = 0 ///< its index in InstanceEntry::on_owners.
    pub var via:  *InstanceEntry? = null ///< the instance whose body uses it; null at a root.
    pub var site: SourceRange     = SourceRange::invalid()

    pub fn _OwnerUse(self) { }
}

/// The most operations a generic value argument has. Only a chain of instances
/// comes near it: `-> B<N + N>` on a member, once the sum does not fold, doubles
/// the argument with each instance, and the depth limit is far behind.
eval VALUE_PARTS_MAX: u32 = 65536

/// Takes the nodes of the values `t` names from `left`; false once it is 0.
fn _count_value_parts(t: *Type?, left: unsafe *u32) -> bool {
    var *v? = dyn_cast_if_present<TypeExpr>(t)
    if v != &null {
        if *left == 0 {
            return false
        }

        *left -= 1
        for var i: usize = 0; i < v->vops.size(); ++i {
            if !_count_value_parts(v->vops[i], left) {
                return false
            }
        }
    }

    var *r? = dyn_cast_if_present<RecordType>(t)
    if r != &null {
        for var i: usize = 0; i < r->args.size(); ++i {
            if !_count_value_parts(r->args[i], left) {
                return false
            }
        }
    }

    return true
}

fn _value_too_big(t: *Type?) -> bool {
    var left = VALUE_PARTS_MAX
    return !_count_value_parts(t, unsafe &left)
}

/// `s`, cut where a value in it would fill pages of a diagnostic.
fn _shortened(const s: string) -> string {
    if s.size() <= 1000 {
        return s.copy()
    }

    return s[0..utf8_floor(s, 1000)] + "..."
}

pub class ConformanceChecking derives RecursiveASTVisitor<ConformanceChecking> {
    pub var  sc: *SemaContext
    priv var tu: TypeUtil
    priv var ml: MemberLookup
    /// Where `atomic T` is written, asked at every declaration and type the
    /// walk meets; `_writing` while the type it checks is one of the text.
    priv var _atomics: AtomicTypes
    priv var _writing: bool        = false

    fn ConformanceChecking(self, sc: *SemaContext) {
        self.sc       = sc
        self.tu       = TypeUtil(sc)
        self.ml       = MemberLookup(sc)
        self._atomics = AtomicTypes(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.ml.index_extensions()
        self._indexed = true
        self.run(tu)

        for var i: usize = 0; i < self._rangeless.size(); ++i {
            self._check_instance(self._rangeless[i], self._rangeless_at[i])
        }

        // The selections T read on an assumed conformance, asked for real.
        for var i: usize = 0; i < self.sc->early_partials.size(); ++i {
            self._settle_selection(
                self.sc->early_partials[i],
                self.sc->early_partials_at[i],
            )
        }

        // What the instances this TU uses reach, to the fixpoint: their
        // nonconformance is this TU's to report, beside its own.
        self.discover()
        self._carry_refused()
        self._check_global_allocator()
    }

    /// A call in a body whose `requires` grants a bound (TypeUtil::body_clauses)
    /// is checked with that bound in force (_open_bound_holds).
    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        var saved = self.tu.enter_body(n)
        var *out = RecursiveASTVisitor<ConformanceChecking>::traverse_function_decl(
            self,
            n,
        )

        self.tu.leave_body(saved)
        return out
    }

    /// So is a call in the taken branch of `eval if T impl I`
    /// (TypeUtil::enter_branch).
    fn traverse_conditional_stmt(self,
                                 n: *Statements::ConditionalStmt) -> *Statements::ConditionalStmt {
        if is_null_addr(n) || !n->is_eval {
            return RecursiveASTVisitor<ConformanceChecking>::traverse_conditional_stmt(
                self,
                n,
            )
        }

        if !is_null_addr(n->cond) {
            self.dispatch_expr(n->cond)
        }

        var mark = self.tu.enter_branch(n->cond)
        self.traverse_block(n->then_)
        self.tu.leave_branch(mark)
        if n->else_ != &null {
            self.dispatch_stmt(n->else_)
        }

        return n
    }

    /// `@global_allocator(A)`: A is a class or struct with the five
    /// static functions the strong `kairo_global_*` forwarders call
    /// (EmitIR::_global_allocator), each found by name. Their signatures
    /// are checked by clang against the forwarders: the interface
    /// they make up (FullAllocator) lives in the builtin, which this TU
    /// cannot name from here. Without this, a missing one is a clang error
    /// in generated code.
    priv fn _check_global_allocator(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->global_alloc == &null {
            return
        }

        var *ta? = dyn_cast_if_present<Declarations::TypeAliasDecl>(
            tu->global_alloc,
        )

        if ta == &null || ta->aliased == &null || unwrap!(ta->aliased)->is_poisoned() {
            return
        }

        var at  = tu->global_alloc_at
        var *c? = canon_unqual(unwrap!(ta->aliased)->canonical)
        if c == &null { // T reported the name.
            return
        }

        var *rd? = if (isa<RecordType>(c)) => (cast<RecordType>(c)->decl) else => &null
        if rd == &null
            || (!isa<Declarations::ClassDecl>(rd)) && !isa<Declarations::StructDecl>(rd) {
            var b = self.sc->diag->report(
                DiagID::SC141E,
                at.start,
                f"'{self.tu.str(c)}' cannot be the global allocator: only a class or struct with static allocator functions can",
            )

            b.first(unwrap!(ta->aliased)->range)
            b.emit()
            return
        }

        var names: [string]
        for var k: usize = 0; k < (GlobalAllocFn::COUNT as u8 as usize); ++k {
            names.push(
                AllocNames::global_alloc_member((k as u8) as GlobalAllocFn),
            )
        }

        var *imms? = self.sc->ctx->get_imm_table()
        if imms == &null {
            return
        }

        for var i: usize = 0; i < names.size(); ++i {
            var cands: [*Decl]
            self.ml.lookup(
                c,
                DeclName::ident(imms->intern_ident_copy(names[i])),
                &cands,
            )

            // A private or protected one is not callable from the
            // forwarders, which are free functions outside the class.
            var found                                = false
            var hidden: *Declarations::FunctionDecl? = null
            for var j: usize = 0; j < cands.size(); ++j {
                var *f? = dyn_cast<Declarations::FunctionDecl>(cands[j])
                if f == &null || f->is_method() {
                    continue
                }

                if f->is_private() || f->is_protected() {
                    if hidden == &null {
                        hidden = f
                    }

                    continue
                }

                found = true
                break
            }

            if found {
                continue
            }

            if hidden != &null {
                var hat = decl_name_tok(hidden).range
                var hb = self.sc->diag->report(
                    DiagID::SC141E,
                    at.start,
                    f"'{self.tu.str(c)}' cannot be the global allocator: its static function '{names[i]}' is not public, and the runtime calls it from outside the class",
                )

                hb.first(unwrap!(ta->aliased)->range)
                hb.note(
                    DiagCode(DiagID::SC141N),
                    hat.start,
                    f"'{names[i]}' is declared here",
                )->child_first(hat)
                var written = hidden->visibility_range()
                if written.is_valid() {
                    hb.fix(written, "pub", f"make '{names[i]}' public")
                }

                hb.emit()
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC141E,
                at.start,
                f"'{self.tu.str(c)}' cannot be the global allocator: it has no static function '{names[i]}'",
            )

            b.first(unwrap!(ta->aliased)->range)
            b.note(
                DiagCode(DiagID::SC141N),
                rd->range.start,
                "the global allocator needs static alloc, free, resize, realloc and alloc_zeroed (FullAllocator)",
            )->child_first(rd->range)
            b.emit()
        }
    }

    fn visit_expr(self, e: *Expr) -> bool {
        if is_null_addr(e) || e->is_poisoned() {
            return true
        }

        if e->range.start.is_valid() {
            self._cur_at = e->range
        }

        self._atomics.expr(e)

        // A bounded record's instance is an instantiation site wherever its
        // type turns up: written, inferred, or as an argument of another.
        if e->type_ != &null {
            self._check_type(e->type_, e->range, 0)
        }

        // `Box<i32>::count`: the instance a `::` step's member is named
        // through is used here. The expression's type is the member's, so
        // nothing above names the instance; unchecked, its bounds are not
        // tested and the witness specializations they bind are not
        // emitted, which the backend's check of the bound then rejects.
        if e->kind == ExprKind::ChainExpr {
            var *ch = cast<ChainExpr>(e)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *through? = ch->steps.get(i)->through
                if through != &null {
                    self._check_type(through, e->range, 0)
                }
            }
        }

        if e->kind == ExprKind::TypeCastExpr {
            // `x as T` through a record's `op as` (`s as [T]` on a slice).
            var *tx = cast<TypeCastExpr>(e)
            var *of? = dyn_cast_if_present<Declarations::FunctionDecl>(
                tx->resolved_op,
            )

            if of != &null
                && !tx->op_via_free
                && !is_null_addr(tx->operand)
                && tx->operand->type_ != &null
                && self._check_member_requires_on(
                    of,
                    self.tu.strip_nullable(tx->operand->type_),
                    tx->range,
                    tx->op_instance,
                    tx->type_,
                ) {
                self._quiet_for = tx->op_instance
            }
        }

        // A generic operator's instance (`s |= o` through an extension's
        // `op |=`, a member template's `op []`) is an instantiation site,
        // as a call's is: its bounds are checked and their rows go with it.
        var *oi? = _op_use(e).inst
        if oi != &null {
            self._check_instance(oi, e->range)
            self._use_on(oi, self._op_receiver(e), e->range)
        }

        self._quiet_for = &null

        if e->kind == ExprKind::SubscriptExpr {
            // `r[i]` / `r[i] = v` through a record's `op []` / `op []=`.
            var *sx = cast<SubscriptExpr>(e)
            var *of? = dyn_cast_if_present<Declarations::FunctionDecl>(
                sx->resolved_op,
            )

            if of != &null && !sx->op_via_free && !is_null_addr(sx->base) {
                self._check_member_requires_on(
                    of,
                    sx->base->type_,
                    sx->range,
                    &null,
                )
            }
        }

        if e->kind == ExprKind::BinaryOperatorExpr {
            self._check_tuple_eq(cast<BinaryOperatorExpr>(e))
        }

        if e->kind != ExprKind::CallExpr {
            self._check_fn_value(e)
            self._check_copy_value(e)
            return true
        }

        var *c   = cast<CallExpr>(e)
        var *ie? = c->instance
        if self._check_member_requires(c) {
            self._quiet_for = ie
        }

        if ie != &null {
            self._check_instance(ie, c->range)
            self._use_on(ie, self._owner_type(c), c->range)
        }

        self._quiet_for = &null
        self._check_qualified(c)
        self._check_copy_call(c)
        return true
    }

    /// The values of `f` in its other number types: what the use rules record on a
    /// node is recorded, and one they refuse is dropped. Nothing in one is
    /// instantiated for it: only the instance that takes it is a use (_settle).
    fn traverse_value_forms(self, f: *InitField) {
        for var i: usize = 0; i < f->forms.size(); ++i {
            var *v = f->forms.get(i)
            if v->dropped {
                continue
            }

            var *real = self.sc->hold_diags()
            var at    = self._cur_at
            self._apart = true
            self.dispatch_expr(v->value)
            self._apart  = false
            self._cur_at = at
            v->dropped   = !self.sc->drop_held(real)
        }
    }

    /// Every bound of instance `e`, met: said to the sink alone.
    priv fn _bounds_met(self, e: *InstanceEntry, at: SourceRange) {
        var rows: [*ConformanceRow]
        if !e->dep_args {
            self._bound_rows(e, at, &null, &rows)
        }
    }

    /// `a == b` / `a != b` on a concrete tuple, bound to Eq's `op ==`
    /// (OperatorTyping): the tuple must be Eq, which it is where every
    /// element is. The row is recorded here, and OperatorLowering hands it
    /// to the call it makes (CallExpr::witness_row).
    priv fn _check_tuple_eq(self, b: *BinaryOperatorExpr) {
        if is_null_addr(b->lhs) || b->lhs->type_ == &null {
            return
        }

        var *x? = self.tu.object_of(b->lhs->type_)
        if !self._is_tuple_slot(x, b->resolved_op) {
            return
        }

        var *iface? = self.tu.eq_iface()
        if iface == &null {
            return
        }

        var *row? = self.conforms(x, iface)
        if row == &null || !row->ok {
            self._report(b->range, &null, unwrap!(x), iface, row)
            b->poison()
        }
    }

    /// The operand whose record declares a member operator `e` resolved to;
    /// null for a free one.
    priv fn _op_receiver(self, e: *Expr) -> *Type? {
        match e->kind {
            case ExprKind::BinaryOperatorExpr {
                var *b = cast<BinaryOperatorExpr>(e)
                return if (b->op_via_free) => (&null) else => b->lhs->type_
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<UnaryOperatorExpr>(e)
                return if (u->op_via_free) => (&null) else => u->operand->type_
            } case ExprKind::AssignOperatorExpr {
                var *a = cast<AssignOperatorExpr>(e)
                return if (a->op_via_free) => (&null) else => a->lhs->type_
            } case ExprKind::SubscriptExpr {
                var *s = cast<SubscriptExpr>(e)
                return if (s->op_via_free) => (&null) else => s->base->type_
            } default {
                return &null
            }
        }
    }

    /// The type whose record declares the member `c` calls: the one a static
    /// member is named through, a method's receiver, what a constructor
    /// makes.
    priv fn _owner_type(self, c: *CallExpr) -> *Type? {
        if c->qualifier != &null {
            return c->qualifier
        }

        var *rt? = self._call_receiver(c)
        return if (rt != &null) => (rt) else => c->type_
    }

    /// The type the last step of `c`'s callee is called on; null when the
    /// callee is no chain. A method called by name, `Base<i32>::m(self)` or
    /// the base constructor call `Base<i32>::Base(self)`, is called on its
    /// first argument, as the record that declares it.
    priv fn _call_receiver(self, c: *CallExpr) -> *Type? {
        var *e?  = self.tu.strip_parens(c->callee)
        var *ch? = dyn_cast_if_present<ChainExpr>(e)
        if ch != &null && ch->steps.size() > 0 {
            var *last = ch->steps.get(ch->steps.size() - 1)
            var *m? = dyn_cast_if_present<Declarations::FunctionDecl>(
                last->resolved_decl,
            )

            if last->access_kind == ChainExpr::AccessKind::ColonColon
                && m != &null
                && m->is_method()
                && c->args.size() > 0 {
                return Substitution(self.sc).declaring_record(
                    self._receiver_record(c->args[0]->type_),
                    m,
                )
            }
        }

        var *rt? = self._chain_receiver(e)
        if ch == &null || ch->steps.size() == 0 || !is_atomic_helper(c->helper_call) {
            return rt
        }

        // an atomic's method is declared by the library's class for them, and
        // its clause is about that class's arguments
        return self.tu.atomic_view(
            atomic_object(ch->steps.get(ch->steps.size() - 1), rt),
        )
    }

    priv fn _chain_receiver(self, e: *Expr?) -> *Type? {
        var *ch? = dyn_cast_if_present<ChainExpr>(e)
        if ch == &null || ch->steps.size() == 0 {
            return &null
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        // a member found on a fixed array's slice view or an `@implicit op
        // as` result is called on hop_type, not on the receiver: reading the
        // receiver (`[u8; 4]`, no record) skips the clause, and the
        // primitive's Copyable witness its row carries is never emitted
        var rt: *Type? = last->hop_type
        if rt == &null && ch->steps.size() >= 2 {
            rt = ch->steps.get(ch->steps.size() - 2)->resolved_type
        } else if rt == &null && ch->base != &null {
            rt = unwrap!(ch->base)->type_
        }

        return rt
    }

    /// Instance `e_in`, used on a receiver of type `rt` (read through `d`
    /// when given), is a member template's of a generic record: its entry
    /// holds the member's own arguments only, so what its body reaches at
    /// the record's arguments is a walk of its own, queued here once per
    /// receiver instance for the build. Nothing for any other instance, nor
    /// for a receiver still dependent: the instances of the body that names
    /// it come back here with it bound.
    ///
    /// `site` is the use, in the body of live `via` when given.
    priv fn _use_on(self,
                    e_in: *InstanceEntry?,
                    rt:   *Type?,
                    site: SourceRange,
                    d:    *Deduction?     = null,
                    via:  *InstanceEntry? = null) {
        if self._asking
            || self._apart
            || e_in == &null
            || rt == &null
            || e_in->depth == 0
            || e_in->failed
            || !isa_and_present<Declarations::FunctionDecl>(e_in->primary)
            || decl_is_imported(e_in->primary)
            || decl_extension_of(e_in->primary) != &null {
            return
        }

        var *dc? = unwrap!(e_in->primary)->semantic_dc
        if dc == &null || !dc->is_type_scope() {
            return
        }

        var *t? = self._canon(rt)
        if d != &null {
            t = d->substitute(t)
        }

        // `class D derives Holder<i64>`: the record is the base, at the
        // arguments D gives it.
        var *rec? = panic_base_at(
            &self.tu,
            self._receiver_record(t),
            NameLookup::representative(self.tu.pattern_of(dc->owner_decl())),
            0,
        )

        var owners: [*InstanceEntry]
        while rec != &null && isa<RecordType>(rec) {
            var *r = cast<RecordType>(unwrap!(rec))
            if decl_is_instance(r->decl) {
                var *o? = self.sc->instances->entry_of(r->decl)
                if o == &null || o->failed {
                    return
                }

                owners.push(unwrap!(o))
            }

            rec = canon_unqual(r->outer)
        }

        if owners.size() == 0 {
            return
        }

        var *e = unwrap!(e_in)
        // an error there is shown at the root use, as an instance's own is
        var at = self.sc->instances->add_owner(
            e,
            owners,
            if (via != &null) => (via->use_at) else => site,
        )

        if at != usize::MAX {
            var u = _OwnerUse()
            u.e    = e
            u.at   = at
            u.via  = via
            u.site = site
            self._owed.push(u)
        }
    }

    /// # a generic record's member `requires` at a call

    /// A call of a generic record's method whose `requires` has value
    /// predicates, on a concrete instance: each predicate at the receiver's
    /// arguments, and a false one is the error here, in Kairo's words.
    /// Codegen spells the predicates as the member's trailing C++ clause
    /// (Speller::member_requires), which is what refuses a call this
    /// cannot decide: a record's layout, a trait only C++ answers.
    priv fn _check_member_requires(self, c: *CallExpr) -> bool {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            callee_decl(c, FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl)),
        )

        if f == &null {
            return false
        }

        // A construction's receiver is the record it builds.
        return self._check_member_requires_on(
            f,
            if (c->ctor_decl != &null) => (c->type_) else => self._call_receiver(c),
            c->range,
            c->instance,
        )
    }

    /// _check_member_requires for method `f0` called on a receiver of type
    /// `rt`, reported at `at`. `inst` is the call's own instance (a
    /// generic member's, an extension member's), or null: its arguments
    /// bind the member's and the extension's parameters. `cast_to` is the
    /// target of an `x as T` that calls `f0` as its `op as`: the error then
    /// names the cast and the bound, and its note the type that misses it.
    /// `root` is the instance whose body has the call, when `rt` is known
    /// only there (_at_instance).
    /// The clause of the extension `f0` is in counts as the member's own.
    /// True when a value predicate was reported: the instance's check of the
    /// same clause then says nothing (_quiet_for).
    priv fn _check_member_requires_on(self,
                                      f0:      *Declarations::FunctionDecl,
                                      rt:      *Type?,
                                      at:      SourceRange,
                                      inst:    *InstanceEntry?,
                                      cast_to: *Type? = null,
                                      root:    *InstanceEntry? = null) -> bool {
        var *f = f0
        var *fr? = dyn_cast_if_present<Declarations::FunctionDecl>(
            NameLookup::representative(f),
        )

        if fr != &null {
            f = fr
        }

        var *xreq? = self._ext_clause_of(f)
        if (f->requires_clause == &null && xreq == &null) || !f->is_method() {
            return false
        }

        // `extend i32`: a receiver that is no record still has its
        // extension's clause
        var *rec? = self._receiver_record(rt)
        var *on?  = if (rec != &null) => (rec) else => rt
        if on == &null || on->is_dependent() || on->is_instantiation_dependent() {
            return false
        }

        var d = Deduction(self.sc, &null)
        if rec != &null {
            d.bind_from_record(rec)
        }

        // the block's own parameter names, which need not be the record's
        d.bind_from_extension(f, on)
        if inst != &null {
            d.bind_instance_args(f, inst->args, false)
        }

        // No member's head carries a 'derives' conjunct of its extension, so the
        // backend would run the member for a type that fails it
        var vps: [*Expr]
        self._value_preds(xreq, &vps, true)
        if f->generic_params.size() == 0 {
            self._value_preds(f->requires_clause, &vps)
        }

        for var i: usize = 0; i < vps.size(); ++i {
            var v = self._vp(vps[i], &d, 0, self._values_decidable(vps[i]))
            if !v.known || v.v != 0 {
                continue
            }

            var *c? = dyn_cast<ConstraintExpr>(vps[i])
            if c != &null && !self._lacks_base(c, &d) {
                continue
            }

            var rs    = self.tu.str(on)
            var fname = self._req_name(f)
            var b = self.sc->diag->report(
                DiagID::SC153E,
                self._used_at(root, at).start,
                f"'{fname}' cannot be called on '{rs}': its 'requires' clause does not hold",
            )

            self._at_instance(&b, root, at)
            b.note(
                DiagCode(DiagID::SC153N),
                vps[i]->range.start,
                f"this is false for '{rs}'",
            )->child_first(vps[i]->range)
            b.emit()
            return true
        }

        if rec == &null || f->requires_clause == &null {
            return false
        }

        // `P impl I` on a parameter of the record, of the extension or of
        // the member: the argument for P must conform. C++ drops the member
        // where it does not. Where every one does, their rows go with the
        // instance the member is emitted with, so its witnesses are the
        // conformer's own specializations, as for a bound in the
        // parameter list.
        var ib = self._impl_blocker(f, rec, &d)
        if ib.bound == &null {
            self._pred_rows(&vps, &d, &ib.rows)
            self.sc->instances->add_rows(self._member_home(inst, rec), &ib.rows)

            return false
        }

        var rs  = self.tu.str(rec)
        var xs  = self.tu.str(ib.x)
        var ifs = self.tu.str(ib.iface)
        if cast_to != &null {
            var cb = self.sc->diag->report(
                DiagID::SC153E,
                at.start,
                f"'as {self.tu.str(cast_to)}' on '{rs}' needs '{xs} impl {ifs}', which its 'op as' requires",
            )

            cb.first(at)
            var *xd? = self.tu.record_decl(ib.x)
            if xd != &null && xd->range.is_valid() {
                cb.note(
                    DiagCode(DiagID::SC153N),
                    xd->range.start,
                    f"'{xs}' is declared here and does not implement '{ifs}'",
                )->child_first(xd->range)
            } else {
                cb.note(
                    DiagCode(DiagID::SC153N),
                    ib.bound->range.start,
                    f"'{xs}' does not conform to '{ifs}'",
                )->child_first(ib.bound->range)
            }

            cb.emit()
            return false
        }

        var fname = self._req_name(f)
        var b = self.sc->diag->report(
            DiagID::SC153E,
            self._used_at(root, at).start,
            f"'{fname}' cannot be called on '{rs}': its 'requires' clause does not hold",
        )

        self._at_instance(&b, root, at)
        b.note(
            DiagCode(DiagID::SC153N),
            ib.bound->range.start,
            f"'{xs}' does not conform to '{ifs}'",
        )->child_first(ib.bound->range)
        // A sort whose elements have no order has sorts that are given one.
        var *imms? = self.sc->ctx->get_imm_table()
        if (fname == "sort" || fname == "sort_unstable") && imms != &null {
            var keyed: [*Decl]
            if self.ml.lookup(
                rec,
                DeclName::ident(imms->intern_ident_copy("sort_by_key")),
                &keyed,
            ) {
                b.note(
                    at.start,
                    "'sort_by_key' sorts by a key that has an order, 'sort_by' by a comparison you write",
                )
            }
        }

        b.emit()
        return false
    }

    /// Whether every decidable `P impl I` of constructor `f`'s clause holds
    /// under `d`, where `rec` is the record being constructed. A parameter
    /// that `d` leaves unbound or dependent counts as holding.
    pub fn ctor_bounds_met(self, f: *Decl?, rec: *Type?, d: *Deduction) -> bool {
        var *fd? = dyn_cast_if_present<Declarations::FunctionDecl>(f)
        if fd == &null {
            return true
        }

        return self._impl_blocker(unwrap!(fd), rec, d).bound == &null
    }

    /// Where an error of the call at `at` is reported: at the use of the
    /// instance `root` whose body has the call, when given.
    priv fn _used_at(self, root: *InstanceEntry?, at: SourceRange) -> SourceRange {
        return if (root != &null && root->use_at.start.is_valid()) => (root->use_at) else => at
    }

    /// The label of `b`, reported at _used_at, and with `root` the notes that
    /// lead from there to the call at `at`.
    priv fn _at_instance(self, b: *DiagBuilder, root: *InstanceEntry?, at: SourceRange) {
        if root == &null {
            b->first(at)
            return
        }

        var in_ = self.inst_name(unwrap!(root))
        b->first(self._used_at(root, at), f"'{in_}' is instantiated here")
        b->note(at.start, f"'{in_}' calls it here")->child_first(at)
        self.chain_notes(b, unwrap!(root))
    }

    /// The first `P impl I` of method `f`'s clause that its argument does
    /// not meet, P a parameter of the record `rec` is an instance of, or
    /// of what else `d` binds (the member's own, its extension's).
    /// `bound` is null when every decidable one holds; `rows` then has
    /// theirs.
    priv fn _impl_blocker(self,
                          f:   *Declarations::FunctionDecl,
                          rec: *Type?,
                          d:   *Deduction) -> ImplBlocker {
        var out                       = ImplBlocker{}
        var bounds: [*ConstraintExpr]
        self._impl_bounds(f->requires_clause, &bounds)
        var *rd? = self.tu.record_decl(rec)
        if bounds.size() == 0 || rd == &null {
            return out
        }

        var *pat? = NameLookup::representative(self.tu.pattern_of(rd))
        var rargs = self.tu.record_args(rec)
        for var i: usize = 0; i < bounds.size(); ++i {
            var *bd = bounds[i]
            if is_null_addr(bd->rhs) || bd->rhs->canonical == &null {
                continue
            }

            var x:   *Type? = null
            var *gp?        = self._param_named(bd, pat)
            if gp != &null {
                if gp->is_pack || (gp->index as usize) >= rargs.size() {
                    continue
                }

                x = canon_unqual(rargs[gp->index as usize])
            } else {
                x = self._bound_arg(bd, d)
            }

            var *iface? = canon_unqual(bd->rhs->canonical)
            if unwrap!(iface)->is_dependent() {
                iface = d->substitute(iface)
            }

            if x == &null || iface == &null || x->is_dependent() || iface->is_dependent() {
                continue
            }

            var *row? = self.conforms(x, iface)
            if row != &null && row->ok {
                self._push_closure(
                    row,
                    x,
                    &out.rows,
                    SourceRange::invalid(),
                    bd,
                )

                continue
            }

            if row == &null {
                continue
            }

            out.bound = bd
            out.x     = x
            out.iface = iface
            return out
        }

        return out
    }

    /// What `d` makes the type conjunct `c` constrains: a parameter's
    /// argument, or an associated type read at the arguments (`J::Item`
    /// with J := Gen is Gen's Item). Null when nothing is bound or the
    /// result is still dependent.
    priv fn _bound_arg(self, c: *ConstraintExpr, d: *Deduction) -> *Type? {
        var *ch? = dyn_cast_if_present<ChainExpr>(self.tu.strip_parens(c->lhs))
        if ch != &null && ch->steps.size() > 0 {
            var *st = ch->steps.get(ch->steps.size() - 1)
            if st->resolved_type == &null
                || !isa_and_present<AssocType>(canon_unqual(st->resolved_type)) {
                return &null
            }

            var *s? = d->substitute(canon_unqual(st->resolved_type))
            return if (s != &null) => (canon_unqual(s)) else => &null
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->lhs),
        )

        if id == &null {
            return &null
        }

        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        var *x? = d->lookup(gp->owner, gp->index)
        if x == &null {
            x = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        return if (x != &null) => (canon_unqual(x)) else => &null
    }

    /// Binds in `ded` each parameter of `owner` that only a bound mentions:
    /// `T impl To<U>` gives U from the one instance of `To` that T's argument
    /// conforms to, and a parameter bound this way can feed another bound.
    /// What is already bound stays, and a default whose instance conforms
    /// counts as one of the instances. Returns why a bound left a parameter
    /// open, "" when none did.
    ///
    /// Nothing is deduced while an argument of `owner` is the caller's own
    /// parameter: that call has no instance, and C++ cannot deduce it.
    pub fn deduce_from_bounds(self, owner: *Decl, ded: *Deduction) -> string {
        var why = ""
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            var els: [*Type]
            if gp->is_pack {
                ded->pack_elems(owner, gp->index, &els)
            } else {
                var *b? = ded->lookup(owner, gp->index)
                if b != &null {
                    els.push(unwrap!(b))
                }
            }

            for var k: usize = 0; k < els.size(); ++k {
                if els[k]->is_dependent() {
                    return why
                }
            }
        }

        var *req? = decl_requires_clause(owner)
        if req == &null {
            req = decl_requires_clause(NameLookup::representative(owner))
        }

        var bounds: [*ConstraintExpr]
        self._impl_bounds(req, &bounds)
        var grew = true
        while grew {
            grew = false
            why  = ""
            for var i: usize = 0; i < bounds.size(); ++i {
                var *c = bounds[i]
                if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                    continue
                }

                var *x? = self._bound_arg(c, ded)
                if x == &null || x->is_dependent() {
                    continue
                }

                var keep = ded->keep_unbound
                ded->keep_unbound = true
                var *sp? = ded->substitute(canon_unqual(c->rhs->canonical))
                ded->keep_unbound = keep
                if sp == &null || !unwrap!(canon_unqual(sp))->is_dependent() {
                    continue
                }

                var *pat?         = canon_unqual(sp)
                var hits: [*Type]
                self._conforming_instances(unwrap!(x), unwrap!(pat), owner, ded, &hits)
                if hits.size() == 1 {
                    var had = ded->bindings.size()
                    ded->unify(pat, hits[0], false)
                    grew = grew || ded->bindings.size() > had
                    continue
                }

                if why.size() > 0 {
                    why += ", and "
                }

                why += f"'{self.tu.str(x)}' "
                if hits.size() == 0 {
                    why += f"gives no '{self.tu.str(pat)}'"
                } else {
                    why += "conforms to "
                }

                for var k: usize = 0; k < hits.size(); ++k {
                    if k > 0 {
                        why += " and "
                    }

                    why += f"'{self.tu.str(hits[k])}'"
                }
            }
        }

        return why
    }

    /// The instances of `pat`, an interface with parameters of `owner` still
    /// open (`To<U>`), that `x` conforms to. Conformance is structural, so
    /// the open parameters are read off `x`'s members: each requirement's
    /// signature unified with each member of its name. The defaults of the
    /// open parameters are tried too. conforms() decides every one.
    priv fn _conforming_instances(self,
                                  x:          *Type,
                                  pat:        *Type,
                                  owner:      *Decl,
                                  ded:        *Deduction,
                                  @inout out: [*Type]) {
        var *idecl? = self._iface_decl(pat)
        if idecl == &null {
            return
        }

        var reqs: [*Decl]
        var srcs: [*Type]
        self._reqs(unwrap!(idecl), pat, &reqs, &srcs)
        var partial: [*Type]
        partial.push(pat)
        for var i: usize = 0; i < reqs.size(); ++i {
            var *m? = dyn_cast<Declarations::FunctionDecl>(reqs[i])
            if m == &null || decl_is_ctor_requirement(m) {
                continue
            }

            var cands: [*Decl]
            self.ml.lookup(x, self._name_of(m), &cands)
            var next: [*Type]
            for var p: usize = 0; p < partial.size(); ++p {
                var ds: [*Decl]
                var ss: [*Type] // the requirement's interface at this partial instance.
                self._reqs(unwrap!(idecl), partial[p], &ds, &ss)
                var found = false
                for var j: usize = 0; j < cands.size(); ++j {
                    var *q? = self._instance_read_from(
                        partial[p],
                        ss[i],
                        idecl,
                        m,
                        cands[j],
                        x,
                    )

                    if q != &null {
                        found = true
                        if !(unwrap!(q) in next) {
                            next.push(unwrap!(q))
                        }
                    }
                }

                if !found {
                    next.push(partial[p])
                }
            }

            partial = std::move(next)
        }

        var defaults = Deduction(self.sc, &null)
        var gps      = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp)
                || gp->default_type == &null
                || unwrap!(gp->default_type)->canonical == &null
                || ded->lookup(owner, gp->index) != &null {
                continue
            }

            var *t? = ded->substitute(unwrap!(gp->default_type)->canonical)
            if t != &null && !t->is_dependent() {
                defaults.bind(owner, gp->index, t)
            }
        }

        defaults.keep_unbound = true
        var *dflt? = defaults.substitute(pat)
        if dflt != &null {
            partial.push(unwrap!(canon_unqual(dflt)))
        }

        for var i: usize = 0; i < partial.size(); ++i {
            var *q = partial[i]
            if q->is_dependent() || q in out {
                continue
            }

            // A conformance with two implementations still names this
            // instance; the check at the instance reports the clash.
            var *row? = self.conforms(x, q)
            if row != &null && (row->ok || row->clash != &null) {
                out.push(q)
            }
        }
    }

    /// `pat` with the parameters member `cand` of `x` gives it when read as
    /// requirement `m` of `src`; null when the signatures do not unify or
    /// nothing is learned.
    priv fn _instance_read_from(self,
                                pat:   *Type,
                                src:   *Type,
                                idecl: *Declarations::InterfaceDecl?,
                                m:     *Declarations::FunctionDecl,
                                cand:  *Decl,
                                x:     *Type) -> *Type? {
        var *f? = dyn_cast<Declarations::FunctionDecl>(cand)
        if f == &null
            || f->is_poisoned()
            || self._owned_by_interface(f)
            || f->params.size() != m->params.size()
            || f->generic_params.size() != m->generic_params.size() {
            return &null
        }

        var d = Deduction(self.sc, &null)
        for var i: usize = 0; i <= m->params.size(); ++i {
            var mt: *Type? = null
            var ct: *Type? = null
            if i == m->params.size() {
                mt = self._as_conformer(m->return_type, x, src, idecl, m, f)
                ct = self._as_candidate(f->return_type, f, x)
            } else if !is_null_addr(m->params[i])
                && !is_null_addr(f->params[i])
                && !m->params[i]->is_self {
                mt = self._as_conformer(
                    m->params[i]->type_,
                    x,
                    src,
                    idecl,
                    m,
                    f,
                )

                ct = self._as_candidate(f->params[i]->type_, f, x)
            }

            if mt != &null
                && ct != &null
                && mt->is_dependent()
                && d.unify(mt, ct, false) == ImplicitRank::None {
                return &null
            }
        }

        d.keep_unbound = true
        var *q? = d.substitute(pat)
        if q == &null || canon_unqual(q) == pat {
            return &null
        }

        return canon_unqual(q)
    }

    /// The instance a member called on `rec` is emitted with: the call's
    /// own (`inst`) when it has one, else the record's.
    priv fn _member_home(self, inst: *InstanceEntry?, rec: *Type) -> *InstanceEntry? {
        if inst != &null {
            return inst
        }

        var *rd? = self.tu.record_decl(rec)
        if rd == &null {
            return &null
        }

        var args: [*Type]
        var ra            = self.tu.record_args(rec)
        for var i: usize = 0; i < ra.size(); ++i {
            args.push(ra[i])
        }

        return self.sc->instances->find(
            NameLookup::representative(self.tu.pattern_of(rd)),
            unsafe &args,
        )
    }

    /// What a receiver of type `t` stands on, through pointers, references
    /// and `?`.
    priv fn _receiver_object(self, t: *Type?) -> *Type? {
        var *c?     = self._canon(t)
        var n:  u32 = 0
        while c != &null && n < 8 {
            n += 1
            if isa<PointerType>(c) {
                c = self._canon(cast<PointerType>(c)->pointee)
                continue
            }

            if isa<CXXLValueRefType>(c) {
                c = self._canon(cast<CXXLValueRefType>(c)->referee)
                continue
            }

            if isa<CXXRValueRefType>(c) {
                c = self._canon(cast<CXXRValueRefType>(c)->referee)
                continue
            }

            if isa<NullableType>(c) {
                c = self._canon(cast<NullableType>(c)->inner)
                continue
            }

            break
        }

        return c
    }

    /// The concrete record a method is called on, through pointers,
    /// references and `?`; null for anything else or a dependent one.
    priv fn _receiver_record(self, t: *Type?) -> *Type? {
        var *c? = self._receiver_object(t)
        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return &null
        }

        return c
    }

    /// The value conjuncts of clause `e` (not `impl` / `derives`), and with
    /// `bases` its `derives` ones too
    priv fn _value_preds(self, e: *Expr?, out: *[*Expr], bases: bool = false) {
        var leaves: [*Expr]
        conjuncts(e, &leaves)
        for var i: usize = 0; i < leaves.size(); ++i {
            var *c? = dyn_cast<ConstraintExpr>(leaves[i])
            if c == &null || bases && c->is_derives() {
                out->push(leaves[i])
            }
        }
    }

    /// `derives` conjunct `c` is known false under `d`. The bases of a class from
    /// C++ are not all read (`struct M : Ts...`), so a type that is one, derives
    /// one or has a base that names no class stays undecided
    priv fn _lacks_base(self, c: *ConstraintExpr, d: *Deduction) -> bool {
        var *x? = self._constraint_arg(c, d)
        var v   = self._constraint_vp(c, d)
        if x == &null || !v.known || v.v != 0 {
            return false
        }

        var sub           = Substitution(self.sc)
        var recs: [*Type]
        recs.push(x)
        sub.base_records(x, &recs)
        for var i: usize = 0; i < recs.size(); ++i {
            if self.tu.record_decl(recs[i]) == &null {
                continue
            }

            var *body? = self.sc->record_body(recs[i])
            if body == &null
                || self.tu.is_cxx_record(recs[i])
                || sub.direct_bases(recs[i]).size() < decl_bases(
                    NameLookup::representative(body),
                ).size() {
                return false
            }
        }

        return true
    }

    /// Whether predicate `e` has a subtraction or a negation in it.
    priv fn _negates(self, e0: *Expr?) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return false
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
        if u != &null {
            return u->op_token.kind == TokenKind::OpMinus || self._negates(u->operand)
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(e)
        return b != &null
            && (b->op_token.kind == TokenKind::OpMinus
                || self._negates(b->lhs)
                || self._negates(b->rhs))
    }

    /// Whether a value parameter or an `eval` constant in predicate `e` may be
    /// read at its binding. The evaluator adds in i64, so a subtraction or a
    /// negation on an unsigned parameter that wraps is left to the backend.
    priv fn _values_decidable(self, e: *Expr?) -> bool {
        return !self._negates(e)
    }

    /// Test `e`, whose operands were read since `m`, asks for more than that
    /// they hold (`!`, a comparison), and one of them rests on an open
    /// question: that answer is an assumption, so `e` stays undecided, and is
    /// reported if the question closes with yes (OpenConformances::deny)
    priv fn _denies(self, e: *Expr, const m: OpenMark) -> bool {
        var *q   = &self.sc->open_rows
        var open = q->rests != usize::MAX && q->given == usize::MAX
        if open {
            q->deny(e)
        }

        q->keep(m)
        return open
    }

    /// _vp for `b`, an `&&` or `||`, or for its negation with `neg`, which is
    /// the other one over negated sides. `any`: one side that holds is enough.
    /// A side that settles the answer without an open question takes the
    /// other one out of it, with what that one rests on and the tests it
    /// denies; so does one that may hold beside one whose test is denied
    priv fn _joined_vp(self,
                       b:      *BinaryOperatorExpr,
                       any:    bool,
                       d:      *Deduction,
                       depth:  u32,
                       values: bool,
                       neg:    bool) -> PartialPredValue {
        var out = PartialPredValue{}
        out.v = if (any) => (1) else => 0
        var *q = &self.sc->open_rows
        var m  = q->mark()
        var l  = self._vp(b->lhs, d, depth + 1, values, neg)
        if l.known && (l.v != 0) == any && q->rests == usize::MAX {
            q->forget(m)
            out.known = true
            return out
        }

        var l_free = q->tests.size() == m.tests
        var n      = q->mark()
        var r      = self._vp(b->rhs, d, depth + 1, values, neg)
        if r.known && (r.v != 0) == any && q->rests == usize::MAX {
            q->forget(m)
            out.known = true
            return out
        }

        var r_free = q->tests.size() == n.tests
        if any && l_free && !r_free && (!l.known || l.v != 0) {
            q->forget(n)
            q->keep(m)
            out.known = l.known
            return out
        }

        if any && r_free && !l_free && (!r.known || r.v != 0) {
            q->forget(m)
            r         = self._vp(b->rhs, d, depth + 1, values, neg)
            out.known = r.known
            return out
        }

        q->keep(n)
        q->keep(m)
        if l.known && (l.v != 0) == any || r.known && (r.v != 0) == any {
            out.known = true
        } else if l.known && r.known {
            out.known = true
            out.v     = if (any) => (0) else => 1
        }

        return out
    }

    /// The operand that `b` compares with a boolean literal, null where it is
    /// no such comparison: it is that test itself, or with `flips` its negation
    priv fn _bool_tested(self, b: *BinaryOperatorExpr, @inout flips: bool) -> *Expr? {
        var k = b->op_token.kind
        if k != TokenKind::OpEqualEqual && k != TokenKind::OpExclaimEqual {
            return &null
        }

        var *l? = dyn_cast_if_present<BooleanLiteralExpr>(
            self.tu.strip_parens(b->lhs),
        )

        var *r? = dyn_cast_if_present<BooleanLiteralExpr>(
            self.tu.strip_parens(b->rhs),
        )

        if (l == &null) == (r == &null) {
            return &null
        }

        var lit = if (l != &null) => (unwrap!(l)->value) else => unwrap!(r)->value
        flips = lit == (k == TokenKind::OpExclaimEqual)
        return if (l != &null) => (b->rhs) else => b->lhs
    }

    /// Predicate `e` under `d`, or its negation with `neg`: literals, `!`
    /// `&&` `||`, comparisons and integer arithmetic, `sizeof` / `alignof`
    /// where Sema knows the layout (_measured), `typeof A == B` and `!=`, the
    /// kind queries (_kind_vp), the trivially-copyable / -destructible facts
    /// (`is_..!(T)` and the `__builtin_is_...<T>()` lang items), from
    /// ClassLifecycle, and a conformance or `derives` test (_constraint_vp);
    /// with `values`, an integer value parameter or constant too, which a
    /// clause leaves to the backend. Anything else is unknown
    /// (InstantiationRegistry::requires_holds is the same shape for a
    /// partial's clause)
    priv fn _vp(self,
                e:      *Expr?,
                d:      *Deduction,
                depth:  u32,
                values: bool = false,
                neg:    bool = false) -> PartialPredValue {
        var out = PartialPredValue{}
        var *q  = &self.sc->open_rows
        if e == &null || depth > 64 {
            return out
        }

        if isa<ParenExpr>(e) {
            return self._vp(
                cast<ParenExpr>(e)->inner,
                d,
                depth + 1,
                values,
                neg,
            )
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u  = cast<UnaryOperatorExpr>(e)
            var k   = u->op_token.kind
            var *x? = self.tu.strip_parens(u->operand)
            if (k == TokenKind::OpExclaim || k == TokenKind::KwNot)
                && (neg
                    || isa_and_present<UnaryOperatorExpr>(x)
                    || isa_and_present<BinaryOperatorExpr>(x)) {
                return self._vp(u->operand, d, depth + 1, values, !neg)
            }
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b  = cast<BinaryOperatorExpr>(e)
            var k   = b->op_token.kind
            var any = k == TokenKind::OpPipePipe || k == TokenKind::KwOr
            if any || k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
                return self._joined_vp(b, any != neg, d, depth, values, neg)
            }

            var flips = false
            var *t?   = self._bool_tested(b, &flips)
            if t != &null {
                return self._vp(t, d, depth + 1, values, neg != flips)
            }
        }

        if neg {
            var m = q->mark()
            var x = self._vp(e, d, depth + 1, values)
            if !self._denies(e, m) && x.known {
                out.known = true
                out.v     = if (x.v == 0) => (1) else => 0
            }

            return out
        }

        if isa<BooleanLiteralExpr>(e) {
            out.known = true
            out.v     = if (cast<BooleanLiteralExpr>(e)->value) => (1) else => 0
            return out
        }

        // `T impl I` / `T derives B` as an operand of `!`, `||` or a nested
        // `&&`: a truth value like any other.
        if isa<ConstraintExpr>(e) {
            return self._constraint_vp(cast<ConstraintExpr>(e), d)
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
            var is_size = isa<SizeOfExpr>(e)
            var *ta = if (is_size) => (cast<SizeOfExpr>(e)->type_arg)
                      else => cast<AlignOfExpr>(e)->type_arg
            var *s? = self._subst(ta, d)
            var n   = if (s != &null) => (self._measured(unwrap!(s), is_size, false)) else => -1
            out.known = n >= 0
            out.v     = if (out.known) => (n) else => 0
            return out
        }

        if isa<TypeTraitExpr>(e) {
            var *tt = cast<TypeTraitExpr>(e)
            return self._trait(
                self._subst(tt->type_arg, d),
                tt->fact == TypeTraitKind::TriviallyCopyable,
            )
        }

        if isa<CallExpr>(e) {
            var *c = cast<CallExpr>(e)
            // A lane query: known once its type argument is.
            var lq = lane_query_of(c)
            if !lq.word.is_empty() {
                var *sn = unwrap!(dyn_cast_if_present<NamedIdentExpr>(self.tu.strip_parens(c->callee)))
                var *qt? = self._subst(sn->generic_args.get(0)->ty, d)
                if qt == &null || unwrap!(qt)->is_dependent() {
                    return out
                }

                lq.t      = qt
                out.known = true
                out.v     = (lane_query_value(lq) as i64)
                return out
            }

            var *callee? = callee_decl(c)
            if callee == &null || c->args.size() != 0 {
                return out
            }

            // The queries are the library's: a program's own function of such a
            // name answers for itself, in the backend.
            if is_null_addr(self.sc->g) || !self.sc->g->is_builtin_fid(self.tu.fid_of(callee)) {
                return out
            }

            // `__builtin_is_same<A, B>()`: known once both are concrete.
            if self.tu.decl_name(callee) == "__builtin_is_same" {
                var *sn? = dyn_cast_if_present<NamedIdentExpr>(
                    self.tu.strip_parens(c->callee),
                )

                if sn == &null || sn->generic_args.size() != 2 {
                    return out
                }

                var *l? = self._subst(sn->generic_args.get(0)->ty, d)
                var *r? = self._subst(sn->generic_args.get(1)->ty, d)
                if l == &null || r == &null {
                    return out
                }

                out.known = true
                out.v = if (canon_unqual(l) == canon_unqual(r)) => (1) else => 0
                return out
            }

            var *ni? = dyn_cast_if_present<NamedIdentExpr>(
                self.tu.strip_parens(c->callee),
            )

            if ni == &null || ni->generic_args.size() != 1 {
                return out
            }

            var *arg? = self._subst(ni->generic_args.get(0)->ty, d)
            var copyable = self._is_lang(
                callee,
                WellKnownType::IsTriviallyCopyable,
            )

            if copyable || self._is_lang(callee, WellKnownType::IsTriviallyDestructible) {
                return self._trait(arg, copyable)
            }

            return self._kind_vp(self.tu.decl_name(callee), arg)
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            var k  = u->op_token.kind
            var no = k == TokenKind::OpExclaim || k == TokenKind::KwNot
            var m  = q->mark()
            var x  = self._vp(u->operand, d, depth + 1, values)
            if self._denies(e, m) || !x.known {
                return out
            }

            if no {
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
            if self.tu.compares_types(bn) {
                return self._typeof_vp(bn, d)
            }

            var m = q->mark()
            var l = self._vp(bn->lhs, d, depth + 1, values)
            var r = self._vp(bn->rhs, d, depth + 1, values)
            if self._denies(e, m) || !l.known || !r.known {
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

            out.known = false
            return out
        }

        if values && (isa<NamedIdentExpr>(e) || isa<ChainExpr>(e)) {
            var *n? = lane_index_node(self.sc, e, 0)
            var *te? = dyn_cast_if_present<TypeExpr>(
                if (n != &null) => (d->substitute(n)) else => &null,
            )

            if te != &null && te->is_exact() && te->vmag <= (i64::MAX as u64) {
                out.known = true
                out.v = if (te->vneg) => ((0 as i64) - (te->vmag as i64)) else => (te->vmag as i64)
            }
        }

        return out
    }

    /// Condition `e0` of an `eval if` under `d`, known only where the
    /// backend is sure to agree, so that no program is refused over a branch
    /// it does not take: a type query of a fixed array, which is a class
    /// there, `__builtin_is_same` with an array on one side alone, and `!`,
    /// `&&`, `||` over them. Two arrays are not compared: an instance's
    /// arguments do not keep a `const` the backend sees.
    priv fn _branch_vp(self, e0: *Expr?, d: *Deduction) -> PartialPredValue {
        var out = PartialPredValue{}
        var *e? = self.tu.strip_parens(e0)
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
        if u != &null {
            var k = u->op_token.kind
            var x = self._branch_vp(u->operand, d)
            out.known = x.known && (k == TokenKind::OpExclaim || k == TokenKind::KwNot)
            out.v     = if (x.v == 0) => (1) else => 0
            return out
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(e)
        if b != &null {
            var k   = b->op_token.kind
            var any = k == TokenKind::OpPipePipe || k == TokenKind::KwOr
            if !any && k != TokenKind::OpAmpAmp && k != TokenKind::KwAnd {
                return out
            }

            var l = self._branch_vp(b->lhs, d)
            var r = self._branch_vp(b->rhs, d)
            // one side decides alone: a true one `||`, a false one `&&`
            if l.known && (l.v != 0) == any {
                return l
            }

            return if (l.known || r.known && (r.v != 0) == any) => (r) else => out
        }

        var *c? = dyn_cast_if_present<CallExpr>(e)
        if c == &null || c->args.size() != 0 {
            return out
        }

        var *callee? = callee_decl(unwrap!(c))
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->callee),
        )

        if callee == &null || ni == &null || ni->generic_args.size() == 0 {
            return out
        }

        var name = self.tu.decl_name(callee)
        var *t?  = self._subst(ni->generic_args.get(0)->ty, d)
        var arr  = isa_and_present<FixedArrayType>(canon_unqual(t))
        if name == "__builtin_is_same" && ni->generic_args.size() == 2 {
            var *o? = self._subst(ni->generic_args.get(1)->ty, d)
            out.known = t != &null
                && o != &null
                && arr != isa_and_present<FixedArrayType>(canon_unqual(o))
            return out
        }

        // `__builtin_is_array` is not asked: the backend answers it for the
        // class. An array of nothing has no form of its own there.
        out.known = arr
            && !self.tu.is_zero_sized(t)
            && (name == "__builtin_is_union"
                || name == "__builtin_is_enum"
                || name == "__builtin_is_pointer"
                || name == "__builtin_is_nullable"
                || name == "__builtin_is_integral"
                || name == "__builtin_is_floating_point"
                || name == "__builtin_is_signed"
                || name == "__builtin_is_unsigned"
                || name == "__builtin_is_void")
        return out
    }

    /// Whether the instance `d` binds takes every `eval if` branch of
    /// `path` (SureSite::path); false where this cannot tell.
    pub fn takes_path(self, path: *[SiteGuard], d: *Deduction) -> bool {
        for var i: usize = 0; i < path->size(); ++i {
            var v = self._branch_vp((*path)[i].cond, d)
            if !v.known || (v.v != 0) != ((*path)[i].kind == GuardKind::WhenTrue) {
                return false
            }
        }

        return true
    }

    /// `typeof A == B`, `A == B` / `!=` under `d`, known once both types are concrete.
    /// The types are the typer's, or, in a clause overload resolution asks
    /// about before it is typed, the ones the sides name. Compared whole, as
    /// the backend compares them: `const i32` is not `i32`.
    priv fn _typeof_vp(self, b: *BinaryOperatorExpr, d: *Deduction) -> PartialPredValue {
        var out   = PartialPredValue{}
        var typed = b->type_cmp_lhs != &null
        var *l? = self._subst(
            if (typed) => (b->type_cmp_lhs) else => self.tu.typeof_side_type(b->lhs),
            d,
        )

        var *r? = self._subst(
            if (typed) => (b->type_cmp_rhs) else => self.tu.typeof_side_type(b->rhs),
            d,
        )

        if l == &null || r == &null {
            return out
        }

        out.known = true
        out.v     = if ((l == r) == (b->op_token.kind == TokenKind::OpEqualEqual)) => (1) else => 0
        return out
    }

    /// `t` with `d`'s bindings, canonical, or null while still dependent.
    priv fn _subst(self, t: *Type?, d: *Deduction) -> *Type? {
        if t == &null || t->canonical == &null {
            return &null
        }

        var *s? = d->substitute(t->canonical)
        if s == &null {
            return &null
        }

        var *c? = self._canon(s)
        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return &null
        }

        return c
    }

    /// `__builtin_is_integral`, `__builtin_is_floating_point` or
    /// `__builtin_is_pointer` (`query`) of `t0`, as the backend answers it: a
    /// clause decided otherwise would select a call the backend refuses. Known
    /// for a builtin type, a data pointer and a record.
    priv fn _kind_vp(self, const query: string, t0: *Type?) -> PartialPredValue {
        var out = PartialPredValue{}
        var *t? = canon_unqual(t0)
        var *b? = dyn_cast_if_present<BuiltinType>(t)
        if b == &null && !isa_and_present<PointerType>(t) && !isa_and_present<RecordType>(t) {
            return out
        }

        var yes = false
        if query == "__builtin_is_integral" {
            yes = b != &null
                && (b->info()->is_integer()
                    || b->builtin == BuiltinKind::Bool
                    || b->builtin == BuiltinKind::Char
                    || is_c_character(b->builtin))
        } else if query == "__builtin_is_floating_point" {
            yes = b != &null && b->info()->is_backend_float()
        } else if query == "__builtin_is_pointer" {
            yes = isa_and_present<PointerType>(t)
        } else {
            return out
        }

        out.known = true
        out.v     = if (yes) => (1) else => 0
        return out
    }

    /// A triviality fact of concrete `t`, from ClassLifecycle.
    priv fn _trait(self, t: *Type?, copyable: bool) -> PartialPredValue {
        var out = PartialPredValue{}
        if t == &null {
            return out
        }

        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            t,
            "ConformanceChecking",
        )

        var x = if (copyable) => (f.trivially_copyable) else => f.trivial_dtor
        if x == LifecycleTri::Unknown {
            return out
        }

        out.known = true
        out.v     = if (x == LifecycleTri::Yes) => (1) else => 0
        return out
    }

    priv fn _is_lang(self, d: *Decl?, k: WellKnownType) -> bool {
        if d == &null || is_null_addr(self.sc->well_known) {
            return false
        }

        var *ld? = self.sc->well_known->get(k)
        return ld != &null && NameLookup::representative(d) == NameLookup::representative(ld)
    }

    fn visit_type(self, t: *Type) -> bool {
        if !is_null_addr(t) && t->range.start.is_valid() {
            self._cur_at = t->range
        }

        if !is_null_addr(t) {
            self._atomics.written(t)
            self._writing = true
            self._check_type(t, t->range, 0)
            self._writing = false
        }

        // `Holder<i32>::Element`: the type is the member's, so nothing
        // above names the instance a qualifier segment was read at, as for
        // a `::` step in an expression (visit_expr).
        if !is_null_addr(t) && t->kind == TypeKind::ChainType {
            var *ct = cast<ChainType>(t)
            for var i: usize = 0; i + 1 < ct->segments.size(); ++i {
                var *seg = ct->segments.get(i)
                if !is_null_addr(seg) && seg->resolved_type != &null {
                    self._check_type(seg->resolved_type, seg->range, 0)
                    self._check_extension_member(
                        ct->segments.get(i + 1),
                        seg->resolved_type,
                    )
                }
            }
        }

        if !is_null_addr(t)
            && t->canonical != &null
            && isa_and_present<AssocType>(canon_unqual(t->canonical)) {
            self._check_assoc_args(
                cast<AssocType>(unwrap!(canon_unqual(t->canonical))),
                t->range,
            )
        }

        return true
    }

    /// `seg` names a member an `extend` block declares, read at instance
    /// `x` (`Wrap<i32>::G` for `extend <T impl Named> Wrap<T> { type G =
    /// T }`): the block's bounds hold at `x`, as at a call of one of its
    /// methods (extends.md: checked at every use of a member). SC162E at
    /// the member otherwise.
    priv fn _check_extension_member(self, seg: *ChainType::ChainSegment?, x: *Type?) {
        if seg == &null {
            return
        }

        var *ext? = decl_enclosing_extension(seg->resolved_decl)
        if ext == &null {
            return
        }

        var fail = ImplBlocker{}
        var *b? = self._extension_bound_rows(ext, canon_unqual(x), &null, &fail)
        if b == &null || fail.x == &null || fail.iface == &null {
            return
        }

        self._report(
            seg->range,
            b,
            unwrap!(fail.x),
            fail.iface,
            self.conforms(fail.x, fail.iface),
        )
    }

    /// A generic associated type named at concrete arguments (`T::Map<i32>`
    /// of `type <K impl Hash> Map`): each meets its parameter's bounds,
    /// as a generic record's arguments do. A dependent argument is its own
    /// declaration's to bound.
    priv fn _check_assoc_args(self, a: *AssocType, at: SourceRange) {
        var *ta? = dyn_cast_if_present<Declarations::TypeAliasDecl>(a->assoc)
        if ta == &null || a->args.size() == 0 {
            return
        }

        for var k: usize = 0; k < a->args.size() && k < unwrap!(ta)->generic_params.size(); ++k {
            var *x? = canon_unqual(a->args[k])
            if x == &null || x->is_dependent() || x->is_instantiation_dependent() {
                continue
            }

            var bs: [*ConstraintExpr]
            self.tu.assoc_param_bounds(unwrap!(ta), k, &bs)
            for var i: usize = 0; i < bs.size(); ++i {
                var *c = bs[i]
                if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                    continue
                }

                var *iface? = canon_unqual(c->rhs->canonical)
                if unwrap!(iface)->is_dependent() {
                    continue
                }

                var *row? = self.conforms(x, iface)
                if row == &null || row->ok {
                    continue
                }

                self._report(at, c, x, iface, row)
                return
            }
        }
    }

    fn visit_decl(self, d: *Decl) -> bool {
        if is_null_addr(d) {
            return true
        }

        self._atomics.decl(d)
        if d->is_poisoned() {
            return true
        }

        if d->range.start.is_valid() {
            self._cur_at = d->range
        }

        if isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d) {
            if isa<Declarations::ClassDecl>(d) {
                self._check_bases(cast<Declarations::ClassDecl>(d))
                self._check_param_bases(cast<Declarations::ClassDecl>(d))
            }

            var edges = decl_implements(d)
            for var i: usize = 0; i < edges.size(); ++i {
                self._check_declared(d, self._self_type(d), edges.get(i))
            }
        } else if isa<Declarations::ExtensionDecl>(d) {
            var *x = cast<Declarations::ExtensionDecl>(d)
            var *t? = if (x->target != &null) => (self._canon(x->target)) else => &null
            for var i: usize = 0; i < x->implements.size(); ++i {
                self._check_declared(d, t, x->implements.get(i))
            }
        } else if isa<Declarations::InterfaceDecl>(d) {
            self._check_assoc_defaults(cast<Declarations::InterfaceDecl>(d))
        }

        return true
    }

    /// # what a class may derive

    /// SC353E for a base edge of `cd` that names no class a class may
    /// derive (classes-inheritance.mdx): a primitive or any other type that
    /// is no record, an interface (conformance is `impl`), a Kairo struct,
    /// union or enum, or a `final` class. An imported C++ class or struct
    /// is a base like a Kairo class. A type-parameter edge is
    /// _check_param_bases's; the class itself as its own base and a base
    /// that is only forward-declared are TypeCycleCheck's.
    priv fn _check_bases(self, cd: *Declarations::ClassDecl) {
        if decl_is_instance(cd) || decl_is_imported(cd) {
            return
        }

        var cn         = self.tu.decl_name(cd)
        var *self_rep? = NameLookup::representative(decl_pattern(cd))

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e)
                || is_null_addr(e->base)
                || e->base->is_poisoned()
                || e->base->canonical == &null
                || self.tu.param_edge(e) != &null {
                continue
            }

            var *c?         = canon_unqual(e->base->canonical)
            var bn          = self.tu.str(c)
            var why         = ""
            var *rd?        = self.tu.record_decl(c)
            var bd:  *Decl? = null
            if rd != &null {
                bd = NameLookup::representative(self.tu.pattern_of(rd))
            }

            if bd == &null {
                why = f"'{bn}' is not a class"
            } else if bd == self_rep {
                continue
            } else if isa<Declarations::InterfaceDecl>(bd) {
                why = f"'{bn}' is an interface; a class conforms to an interface with 'impl': 'class {cn} impl {bn}'"
            } else if isa<Declarations::StructDecl>(bd) {
                if !decl_is_imported(bd) {
                    why = f"'{bn}' is a struct; a class derives a class, and holds a struct as a field"
                }
            } else if !isa<Declarations::ClassDecl>(bd) {
                why = f"'{bn}' is not a class"
            } else if cast<Declarations::ClassDecl>(bd)->is_final
                || cast<Declarations::ClassDecl>(bd)->ffi_is_final {
                why = f"'{bn}' is final"
            }

            if why.size() == 0 {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC353E,
                e->range.start,
                f"'{cn}' cannot derive '{bn}': {why}",
            )

            b.first(e->range)
            if bd != &null && bd->range.start.is_valid() && !decl_is_imported(bd) {
                var tok = decl_name_tok(bd)
                b.note(
                    DiagCode(DiagID::SC353N),
                    tok.range.start,
                    f"'{bn}' is declared here",
                )->child_first(tok.range)
            }

            b.emit()
        }
    }

    /// # a base that is a type parameter (TypeUtil::param_edge)

    /// `class <A derives Base> Hooked derives A`, at the declaration: the
    /// forms whose body cannot be checked once against a known base, or
    /// that nothing builds yet, are refused here, each by name (SC351E).
    /// An accepted edge reads as its bound's class everywhere the class's
    /// own body is checked.
    priv fn _check_param_bases(self, cd: *Declarations::ClassDecl) {
        if decl_is_instance(cd) || decl_is_imported(cd) {
            return
        }

        var seen_one = false
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e  = cd->derives_list.get(i)
            var *g? = self.tu.param_edge(e)

            if g == &null {
                continue
            }

            var pn = self.tu.str(g)
            var cn = self.tu.decl_name(cd)
            var gps = decl_generic_params(g->owner)
            var gp: *Declarations::GenericParamDecl? = null
            if (g->param_index as usize) < gps.size() {
                gp = gps[g->param_index as usize]
            }

            var why = ""
            var own = g->owner != &null
                && NameLookup::representative(g->owner) == NameLookup::representative(
                    cd,
                )

            var ncls = self.tu.bound_classes(g).size()
            if !own {
                why = f"'{pn}' is a type parameter of an enclosing declaration, not of '{cn}'; a class derives only its own type parameter (not supported yet)"
            } else if g->is_pack || (gp != &null && gp->is_pack) {
                why = f"'{pn}' is a parameter pack; a base is one class (not supported yet)"
            } else if gp != &null && gp->is_const_param {
                why = f"'{pn}' is a value parameter, not a type"
            } else if gp != &null && gp->kind_bound == Declarations::GenericParamKindBound::Duck {
                why = f"'{pn}' is declared ': type', so nothing is known of the base; give it a class bound: '{pn} derives SomeBase'"
            } else if ncls == 0 {
                why = f"'{pn}' has no 'derives' bound that names a class, so the body of '{cn}' could assume nothing of its base; write '<{pn} derives SomeBase>'"
            } else if ncls > 1 {
                why = f"'{pn}' has more than one class in its 'derives' bounds; a type-parameter base with several bound classes is not supported yet"
            } else if e->is_virtual {
                why = "a 'virtual' base that is a type parameter is not supported yet"
            } else if seen_one {
                why = f"'{cn}' already derives another of its type parameters; more than one type-parameter base is not supported yet"
            } else if self._writes_transfer(cd) {
                why = f"'{cn}' writes its own '@copy' or '@move' constructor, which would have to transfer the base through a constructor the bound of '{pn}' does not promise; declare it '= default' or leave it out (not supported yet)"
            }

            seen_one = true
            if why.size() == 0 {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC351E,
                e->range.start,
                f"'{cn}' cannot derive its type parameter '{pn}': {why}",
            )

            b.first(e->range)
            if gp != &null && gp->range.start.is_valid() {
                b.note(
                    DiagCode(DiagID::SC351N),
                    gp->range.start,
                    f"'{pn}' is declared here",
                )->child_first(gp->range)
            }

            b.emit()
        }
    }

    /// `cd` declares a `@copy` or `@move` constructor with a body.
    priv fn _writes_transfer(self, cd: *Declarations::ClassDecl) -> bool {
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) || m->transfer == Declarations::TransferKind::NotTransfer {
                continue
            }

            if m->body_kind == Declarations::FnBodyKind::Block
                || m->body_kind == Declarations::FnBodyKind::Expr {
                return true
            }
        }

        return false
    }

    /// The first member a class from `arg` up to (not including) `bound`
    /// declares that takes the place of one `bound` has: a field of the
    /// same name, or a method with the same name and parameter types as a
    /// non-virtual one. The body of a class deriving its parameter binds
    /// such a name in `bound`, while each instance's C++ finds the nearer
    /// one, so the two would differ. An override of a virtual is the one
    /// redeclaration that agrees. Empty when there is none; otherwise the
    /// reason, naming both. Imported classes are not read: C++ hides by
    /// name, and what it calls there is clang's to say.
    priv fn _hides_bound(self, arg: *Type, bound: *Type) -> string {
        var sub            = Substitution(self.sc)
        var below: [*Type]
        var above: [*Type]
        below.push(unwrap!(canon_unqual(arg)))
        sub.base_records(arg, &below)
        above.push(unwrap!(canon_unqual(bound)))
        sub.base_records(bound, &above)
        for var i: usize = 0; i < below.size(); ++i {
            var *bd? = self.sc->record_body(below[i])
            if bd == &null || decl_is_imported(bd) {
                continue
            }

            var is_above = false
            for var k: usize = 0; k < above.size(); ++k {
                if self.sc->record_body(above[k]) == bd {
                    is_above = true
                    break
                }
            }

            if is_above {
                continue
            }

            var bn = self.tu.decl_name(bd)
            var fs = decl_fields(bd)
            var ms = decl_methods(bd)
            for var k: usize = 0; k < above.size(); ++k {
                var *ad? = self.sc->record_body(above[k])
                if ad == &null {
                    continue
                }

                var an  = self.tu.decl_name(ad)
                var afs = decl_fields(ad)
                var ams = decl_methods(ad)
                for var x: usize = 0; x < fs.size(); ++x {
                    if is_null_addr(fs[x]) {
                        continue
                    }

                    var nm = self.tu.decl_name(fs[x])
                    for var y: usize = 0; y < afs.size(); ++y {
                        if !is_null_addr(afs[y]) && self.tu.decl_name(afs[y]) == nm {
                            return f"'{bn}' declares a field '{nm}' that hides the one of '{an}'"
                        }
                    }
                }

                for var x: usize = 0; x < ms.size(); ++x {
                    var *m = ms[x]
                    if is_null_addr(m) || m->is_implicit {
                        continue
                    }

                    var nm = self._member_name(m)
                    if nm == bn || nm.size() == 0 {
                        continue // a constructor, a destructor.
                    }

                    for var y: usize = 0; y < ams.size(); ++y {
                        var *o = ams[y]
                        if is_null_addr(o) || o->is_operator != m->is_operator {
                            continue
                        }

                        if self._member_name(o) != nm || !self._same_params(m, o) {
                            continue
                        }

                        var is_virtual = o->abi == Declarations::AbiKind::Virtual
                            || o->abi == Declarations::AbiKind::Override
                            || o->body_kind == Declarations::FnBodyKind::Virtual
                        if !is_virtual {
                            return f"'{bn}' declares a method '{nm}' with the parameters of the non-virtual one of '{an}', which it hides"
                        }
                    }
                }
            }
        }

        return ""
    }

    /// What _hides_bound compares a method by: its name, an operator's
    /// symbol; empty for a destructor, which hides nothing.
    priv fn _member_name(self, m: *Declarations::FunctionDecl) -> string {
        if !m->is_operator {
            return self.tu.decl_name(m)
        }

        if m->op_token.size() > 0 && m->op_token[0].kind == TokenKind::KwFinally {
            return ""
        }

        return "op " + OperatorFacts::symbol(m)
    }

    /// `a` and `b` take the same parameters after `self`, by canonical type.
    priv fn _same_params(self,
                         a: *Declarations::FunctionDecl,
                         b: *Declarations::FunctionDecl) -> bool {
        if a->params.size() != b->params.size() {
            return false
        }

        for var i: usize = 0; i < a->params.size(); ++i {
            var *pa = a->params[i]
            var *pb = b->params[i]
            if is_null_addr(pa) || is_null_addr(pb) {
                return false
            }

            if pa->is_self || pb->is_self {
                if pa->is_self != pb->is_self {
                    return false
                }

                continue
            }

            if pa->type_ == &null || pb->type_ == &null {
                return false
            }

            if canon_unqual(unwrap!(pa->type_)->canonical) != canon_unqual(
                unwrap!(pb->type_)->canonical,
            ) {
                return false
            }
        }

        return true
    }

    /// Live instance `e` of a class that derives its type parameter: the
    /// argument becomes a base, so it has to be a class a class may derive
    /// (SC352E, at the use, with the chain): not `final`, built from
    /// nothing, since the base of such a class is always
    /// default-constructed, and hiding nothing of the bound (_hides_bound).
    /// An imported C++ class's constructors are clang's to judge. A class
    /// that derives the instance itself is TypeCycleCheck's.
    priv fn _check_param_base_args(self, e: *InstanceEntry?) {
        if e == &null || e->primary == &null || !e->use_at.start.is_valid() {
            return
        }

        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(e->primary)
        if cd == &null {
            return
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *edge = cd->derives_list.get(i)
            var *g?   = self.tu.param_edge(edge)

            if g == &null || g->is_pack || (g->param_index as usize) >= e->args.size() {
                continue
            }

            var *a? = canon_unqual(e->args[g->param_index as usize])
            if a == &null || a->is_dependent() || a->is_instantiation_dependent() {
                continue
            }

            var an                             = self.tu.str(a)
            var why                            = ""
            var *rd?                           = self.tu.record_decl(a)
            var ac:  *Declarations::ClassDecl? = null
            if rd != &null {
                ac = dyn_cast_if_present<Declarations::ClassDecl>(
                    NameLookup::representative(self.tu.pattern_of(rd)),
                )
            }

            if ac == &null {
                why = f"'{an}' is not a class"
            } else if ac->is_final || ac->ffi_is_final {
                why = f"'{an}' is final"
            } else if self.sc->only_forward(rd) {
                why = f"'{an}' is only forward-declared, so it is not complete here"
            } else if !decl_is_imported(ac) {
                var nd = Substitution(self.sc).why_no_default(a)
                if nd.size() > 0 {
                    why = f"the base of '{self.inst_name(e)}' is built by its default constructor, and {nd}"
                }
            }

            if why.size() == 0 {
                var bcs = self.tu.bound_classes(g)
                if bcs.size() > 0 {
                    var hid = self._hides_bound(a, bcs[0])
                    if hid.size() > 0 {
                        why = f"{hid}, and '{self.tu.decl_name(e->primary)}' is checked against '{self.tu.str(bcs[0])}'"
                    }
                }

                // The size a `*X` is destroyed with is the most derived
                // class's, through a hook every class with a virtual
                // destructor overrides. The mixin has the hook when its
                // bound's class has the destructor; an argument that adds
                // one below the bound would be measured without the mixin.
                if why.size() == 0
                    && bcs.size() > 0
                    && !decl_is_imported(ac)
                    && lifecycle_of(self.sc)->facts_of_type(a).virtual_dtor == LifecycleTri::Yes
                    && lifecycle_of(self.sc)->facts_of_type(
                        bcs[0],
                    ).virtual_dtor != LifecycleTri::Yes {
                    why = f"'{an}' has a virtual destructor and '{self.tu.str(bcs[0])}', the bound '{self.tu.decl_name(e->primary)}' is checked against, has none; declare 'virtual fn op finally(self)' in '{self.tu.str(bcs[0])}'"
                }
            }

            if why.size() == 0 {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC352E,
                e->use_at.start,
                f"'{self.inst_name(e)}' cannot derive '{an}': {why}",
            )

            b.first(e->use_at, f"'{self.inst_name(e)}' is instantiated here")
            b.note(
                DiagCode(DiagID::SC352N),
                edge->range.start,
                f"'{self.tu.decl_name(e->primary)}' derives its type parameter here",
            )->child_first(edge->range)
            self.chain_notes(&b, e)
            b.emit()
        }
    }

    /// interfaces.md, Defaults: "a default must satisfy its own bounds,
    /// checked once, at the interface declaration, with Self abstract". A
    /// concrete default by conformance; a default that is another
    /// associated type (`= Self::Node`) by that type's own bounds, all it is
    /// known to have while Self is abstract. Any other default naming Self
    /// (`(Self::Node, Self::Node)`) is not decided here (no conformance
    /// question can be asked of it before a conformer exists).
    priv fn _check_assoc_defaults(self, id: *Declarations::InterfaceDecl) {
        if id->compose_state != 2 {
            return
        }

        for var j: usize = 0; j < id->requirements.size(); ++j {
            var *rq = id->requirements.get(j)
            if rq->leaf != u32::MAX {
                continue
            }

            var *ta? = dyn_cast<Declarations::TypeAliasDecl>(rq->decl)
            if ta == &null
                || ta->is_poisoned()
                || ta->aliased == &null
                || unwrap!(ta->aliased)->canonical == &null {
                continue
            }

            var *dflt?                    = canon_unqual(unwrap!(ta->aliased)->canonical)
            var bounds: [*ConstraintExpr]
            self.tu.assoc_own_bounds(ta, &bounds)
            for var i: usize = 0; i < bounds.size(); ++i {
                var *c = bounds[i]
                if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                    continue
                }

                var *iface? = canon_unqual(c->rhs->canonical)
                if unwrap!(iface)->is_dependent() {
                    continue
                }

                var ok = true
                if isa_and_present<AssocType>(dflt) {
                    ok = false
                    var has = Substitution(self.sc).bound_ifaces(unwrap!(dflt))
                    for var k: usize = 0; k < has.size(); ++k {
                        if self._iface_derives(has[k], iface, 0) {
                            ok = true
                            break
                        }
                    }
                } else if unwrap!(dflt)->is_dependent() {
                    continue
                } else {
                    var *row? = self.conforms(dflt, iface)
                    ok = row != &null && row->ok
                }

                if ok {
                    continue
                }

                var nm = self.sc->ctx->get_spelling(ta->name)
                var ds = self.tu.str(dflt)
                var is = self.tu.str(iface)
                var b = self.sc->diag->report(
                    DiagID::SC154E,
                    unwrap!(ta->aliased)->range.start,
                    f"the default of associated type '{nm}' is '{ds}', which does not meet its bound '{is}'",
                )

                b.first(unwrap!(ta->aliased)->range)
                b.note(c->range.start, "the bound is declared here")->child_first(
                    c->range,
                )

                b.emit()
            }
        }
    }

    /// Interface type `have` is `want` or derives it.
    priv fn _iface_derives(self, have: *Type?, want: *Type?, depth: u32) -> bool {
        if have == &null || want == &null || depth > 32 {
            return false
        }

        if canon_unqual(have) == canon_unqual(want) {
            return true
        }

        var *d? = self._iface_decl(canon_unqual(have))
        if d == &null {
            return false
        }

        for var i: usize = 0; i < d->derives_list.size(); ++i {
            var *e = d->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            if self._iface_derives(
                canon_unqual(e->base->canonical),
                want,
                depth + 1,
            ) {
                return true
            }
        }

        return false
    }

    /// The type a record declares for itself: `R`, or `R<T, U>` over its
    /// own parameters for a generic one (TypeResolve's `_self_record`).
    /// Null for a record nested in a generic: its witness would be a member
    /// of a template, which a partial specialization cannot key on.
    priv fn _self_type(self, d: *Decl) -> *Type? {
        var *rep? = NameLookup::representative(d)
        var *dc0? = d->semantic_dc
        var *o?   = if (dc0 != &null) => (dc0->owner_decl()) else => &null
        for var depth: u32 = 0; o != &null && depth < 32; ++depth {
            if decl_generic_params(o).size() > 0 {
                return &null
            }

            var *dc? = o->semantic_dc
            o = if (dc != &null) => (dc->owner_decl()) else => &null
        }

        return self.tu.self_record(rep)
    }

    /// A DECLARED conformance of `x` to `base`, written on `by`: its
    /// row, recorded so EmitPlan can admit the witness specialization where
    /// `by` is emitted, with no Kairo instance to reach it: a C++ host
    /// instantiating a bounded template with X is the use Kairo never sees
    /// (Compiler/Spec/Witnesses.md#emission). A GENERIC conformance (`extend <E> Wrap<E> impl
    /// I`, `class <T> Box impl I`) is one row over `by`'s own parameters,
    /// the partial specialization's. A row that does not hold is an error
    /// at the `impl` clause (_report_declared), whether or not anything
    /// uses the conformance (classes.mdx, Interfaces).
    priv fn _check_declared(self, by: *Decl, x: *Type?, edge: *Declarations::InheritEdge?) {
        if x == &null || edge == &null || is_null_addr(edge->base) {
            return
        }

        var *c?     = self._canon(x)
        var *iface? = self._canon(edge->base)
        if c == &null || iface == &null {
            return
        }

        var *idecl? = self._iface_decl(iface)
        if idecl == &null {
            if !decl_is_instance(by)
                && !decl_is_imported(by)
                && !edge->base->is_poisoned()
                && self._reports_clause(by, iface) {
                self.sc->diag->report(
                    DiagID::SC166E,
                    edge->range.start,
                    f"'{self.tu.str(iface)}' is not an interface; an 'impl' clause names interfaces",
                ).first(edge->range)->emit()
            }

            return
        }

        // Dependent on anything but `by`'s own parameters (an enclosing
        // generic's), it is not one partial specialization.
        if (c->is_dependent() || iface->is_dependent()) && !isa<RecordType>(c) {
            return
        }

        var *row? = self.conforms(c, iface, by)
        if row == &null {
            return
        }

        if !row->ok {
            self._report_declared(by, edge, c, iface, idecl, row)
            return
        }

        self.sc->instances->declare_row(by, row)
        // `impl Sub<E>` declares every interface Sub derives too, at the same
        // arguments (row->sources: `Container<E>`): a C++ host bounded on
        // Container finds no specialization for this conformer otherwise.
        // An interface with no requirement of its own is in no source, and
        // its primary serves every conformer.
        for var i: usize = 0; i < row->sources.size(); ++i {
            var *s? = self._canon(row->sources[i])
            if s == &null || s == iface {
                continue
            }

            var *base? = self.conforms(c, s, by)
            if base != &null && base->ok {
                self.sc->instances->declare_row(by, base)
            }
        }
    }

    /// Declared conformance `row` of `x` to `iface`, written as `edge` on
    /// `by`, does not hold: SC162E at the clause, naming every requirement
    /// that is missing, each with a note at its declaration in the
    /// interface, and a fix-it adding a stub for each missing method that
    /// has no member of its name. A failure the use site words more
    /// precisely (an associated type, a constructor or lifecycle
    /// requirement, a witness hidden from this file) is reported as the use
    /// site reports it, at the clause. Two complete implementations in
    /// different files hold here; that is SC163E at the use that sees both.
    /// A redeclared record is reported once (_reports_clause), and the
    /// fix-it goes only on the declaration with the body.
    ///
    /// A generic conformer (`class <T> Box impl I`) is checked only for
    /// what no argument can change: a method requirement with no member of
    /// its name at all, an associated type it neither declares nor has a
    /// default for. A signature, a lifecycle requirement or a bound that
    /// reads a parameter is checked per instance, where a bound meets it.
    ///
    /// An instance, an imported record, and an interface imported from C++
    /// (a concept, which clang checks) are not reported here.
    priv fn _report_declared(self,
                             by:    *Decl,
                             edge:  *Declarations::InheritEdge,
                             x:     *Type,
                             iface: *Type,
                             idecl: *Declarations::InterfaceDecl,
                             row:   *ConformanceRow) {
        if decl_is_instance(by)
            || decl_is_imported(by)
            || decl_is_imported(idecl)
            || !edge->range.start.is_valid()
            || row->clash != &null
            || !self._reports_clause(by, iface) {
            return
        }

        var dep            = x->is_dependent()
        var decls: [*Decl]
        var srcs:  [*Type]
        self._reqs(idecl, row->iface, &decls, &srcs)

        var plain         = row->hidden == &null
        var miss: [usize]
        for var i: usize = 0; i < row->witnesses.size() && i < decls.size(); ++i {
            if row->witnesses[i] != &null {
                continue
            }

            var *ta? = dyn_cast<Declarations::TypeAliasDecl>(decls[i])
            if ta != &null {
                if dep && ta->aliased == &null && !self._declares_alias(x, ta) {
                    miss.push(i)
                }

                plain = false
                continue
            }

            var *m? = dyn_cast<Declarations::FunctionDecl>(decls[i])
            if m == &null {
                continue
            }

            if decl_is_ctor_requirement(m) {
                plain = false
                continue
            }

            // The Copyable lang item's `copy` needs no member: a COPY
            // instance meets it through its copy constructor, which only a
            // type argument decides.
            if dep
                && (self._named_member(x, m) != &null
                    || self._names_derived_source(x, m)
                    || self._is_copy_requirement(
                        self._iface_decl(
                            if (!is_null_addr(srcs[i])) => (srcs[i]) else => iface,
                        ),
                        m,
                    )) {
                continue
            }

            miss.push(i)
        }

        if !dep && !plain {
            self._report(edge->range, &null, x, iface, row)
            return
        }

        if miss.size() == 0 {
            return
        }

        var xs    = self.tu.str(x)
        var is    = self.tu.str(iface)
        var names = ""
        for var k: usize = 0; k < miss.size(); ++k {
            if k > 0 {
                names += ", "
            }

            names += "'" + self._requirement_name(decls[miss[k]]) + "'"
        }

        var all_methods = true
        var all_assoc   = true
        for var k: usize = 0; k < miss.size(); ++k {
            if isa<Declarations::FunctionDecl>(decls[miss[k]]) {
                all_assoc = false
            } else {
                all_methods = false
            }
        }

        var msg = f"'{xs}' declares 'impl {is}' but does not conform to it: it has no {names}"
        if all_methods && miss.size() == 1 {
            msg += " with the requirement's signature"
        } else if all_methods {
            msg += " with the requirements' signatures"
        }

        // Only associated types missing is SC161E, as at a use.
        var code = if (all_assoc) => (DiagID::SC161E) else => DiagID::SC162E
        var d    = self.sc->diag->report(code, edge->range.start, msg.copy())
        d.first(edge->range)

        var stubs = ""
        for var k: usize = 0; k < miss.size(); ++k {
            var *rq  = decls[miss[k]]
            var rn   = self._requirement_name(rq)
            var *src = srcs[miss[k]]
            var why  = f"'{rn}' is required here"
            if !is_null_addr(src) && canon_unqual(src) != iface {
                why = f"'{rn}' is required here, by '{self.tu.str(src)}', which '{is}' derives"
            }

            if rq->range.start.is_valid() {
                d.note(rq->range.start, why)->child_first(rq->range)
            }

            var *m? = dyn_cast<Declarations::FunctionDecl>(rq)
            if m == &null {
                continue
            }

            if !dep && self._note_by_value(&d, x, src, unwrap!(m)) {
                continue
            }

            var *near? = self._named_member(x, m)
            if near != &null {
                self._note_other_shape(&d, unwrap!(near), rn)
                continue
            }

            var *sdecl? = if (!is_null_addr(src)) => (self._iface_decl(
                              canon_unqual(src),
                          ))
                          else => &null
            if m->generic_params.size() == 0 {
                stubs += "    " + self._stub_text(
                    m,
                    x,
                    if (sdecl != &null) => (canon_unqual(src)) else => iface,
                    if (sdecl != &null) => (sdecl) else => idecl,
                ) + "\n"
            }
        }

        var close = by->range.end
        if stubs.size() > 0 && close.is_valid() && self._is_definition(by) {
            d.insert(close.retreat(1), stubs, "add the missing members")
        }

        d.emit()
    }

    /// The note at `near`, the member that has requirement `rn`'s name and
    /// does not fit it.
    priv fn _note_other_shape(self, d: *DiagBuilder, near: *Decl, const rn: string) {
        var *nf = cast<Declarations::FunctionDecl>(near)
        var at = if (nf->is_operator && nf->op_token.size() > 0) => (nf->op_token[0].range)
                 else => decl_name_tok(near).range
        if at.start.is_valid() {
            d->note(
                at.start,
                f"'{rn}' is declared here, with a signature other than the requirement's",
            )->child_first(at)
        }
    }

    /// Whether `by`'s clause naming `iface` is the one a failing declared
    /// conformance is reported at, so a redeclared record gets one error:
    /// the definition's clause when the definition names `iface`, else the
    /// first redeclaration that does. An extension is its own.
    priv fn _reports_clause(self, by: *Decl, iface: *Type) -> bool {
        var links = self._links(by)
        if links.size() < 2 {
            return true
        }

        var first: *Decl? = null
        for var i: usize = 0; i < links.size(); ++i {
            if !self._names_iface(links[i], iface) {
                continue
            }

            if self._is_definition(links[i]) {
                return links[i] == by
            }

            if first == &null {
                first = links[i]
            }
        }

        return first == by
    }

    /// `d` has an `impl` edge whose interface is canonical `iface`.
    priv fn _names_iface(self, d: *Decl, iface: *Type) -> bool {
        var edges = if (isa<Declarations::ExtensionDecl>(d)) => (cast<Declarations::ExtensionDecl>(
                        d,
                    )->implements)
                    else => decl_implements(d)
        for var i: usize = 0; i < edges.size(); ++i {
            var *e = edges.get(i)
            if !is_null_addr(e) && !is_null_addr(e->base) && self._canon(e->base) == iface {
                return true
            }
        }

        return false
    }

    /// `d` is the declaration with the body: the defining link of a class,
    /// struct or union, or any other declaration.
    priv fn _is_definition(self, d: *Decl) -> bool {
        if isa<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(d)->is_this_definition
        }

        if isa<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(d)->is_this_definition
        }

        if isa<Declarations::UnionDecl>(d) {
            return cast<Declarations::UnionDecl>(d)->is_this_definition
        }

        return true
    }

    /// The links of record `d`'s redeclaration chain in source order; `d`
    /// alone for any other declaration.
    priv fn _links(self, d: *Decl) -> [*Decl] {
        var out: [*Decl]
        if isa<Declarations::ClassDecl>(d) {
            var unsafe *h = cast<Declarations::ClassDecl>(d)->first_decl()
            var unsafe *c = h
            while true {
                out.push(unsafe (c as *Declarations::ClassDecl))
                c = c->next_in_chain()
                if c == h {
                    break
                }
            }
        } else if isa<Declarations::StructDecl>(d) {
            var unsafe *h = cast<Declarations::StructDecl>(d)->first_decl()
            var unsafe *c = h
            while true {
                out.push(unsafe (c as *Declarations::StructDecl))
                c = c->next_in_chain()
                if c == h {
                    break
                }
            }
        } else if isa<Declarations::UnionDecl>(d) {
            var unsafe *h = cast<Declarations::UnionDecl>(d)->first_decl()
            var unsafe *c = h
            while true {
                out.push(unsafe (c as *Declarations::UnionDecl))
                c = c->next_in_chain()
                if c == h {
                    break
                }
            }
        } else {
            out.push(d)
        }

        return out
    }

    /// `rq` as a diagnostic names it: an operator by its symbol.
    priv fn _requirement_name(self, rq: *Decl) -> string {
        var *m? = dyn_cast<Declarations::FunctionDecl>(rq)
        if m != &null {
            return self._req_name(m)
        }

        return self.tu.decl_name(rq)
    }

    /// A member of `x` with the name of method requirement `m`, whatever
    /// its signature: an own or inherited member or an extension member,
    /// never the interface's own requirement. Null when there is none.
    /// `src` names an operator to look up in place of `m`'s own name.
    /// `ask` leaves out what is no attempt at `m`: a member an imported C++
    /// record declares, an `op as` to another type, whose result is part of
    /// its name, and one that a false clause removes for `x` (value_dropped).
    priv fn _named_member(self,
                          x:   *Type,
                          m:   *Declarations::FunctionDecl,
                          src: TokenKind = TokenKind::TkUnknown,
                          ask: bool      = false) -> *Decl? {
        var cands: [*Decl]
        var name = if (src != TokenKind::TkUnknown) => (DeclName::op_name(src))
                   else => self._name_of(m)
        self.ml.lookup(x, name, &cands)
        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() || f->is_implicit {
                continue
            }

            if ask
                && (self._is_cxx_member(cands[i])
                    || self.value_dropped(unwrap!(f), x)
                    || m->is_operator
                        && OperatorFacts::single_kind(m) == TokenKind::KwAs
                        && self._canon(f->return_type) != self._canon(
                            m->return_type,
                        )) {
                continue
            }

            if !self._owned_by_interface(cands[i]) {
                return cands[i]
            }
        }

        return &null
    }

    /// Generic conformer `x` has a member named as an operator comparison
    /// requirement `m` is derived from (_derived_implementation), whatever
    /// its signature, which only an instance can check.
    priv fn _names_derived_source(self, x: *Type, m: *Declarations::FunctionDecl) -> bool {
        if !m->is_operator || m->op_token.size() != 1 || m->panic_result != &null {
            return false
        }

        var k = m->op_token[0].kind
        if !OperatorFacts::is_comparison(k) {
            return false
        }

        for var d: usize = 0; OperatorFacts::derived_source(k, d, false) != TokenKind::TkUnknown; ++d {
            if self._named_member(
                x,
                m,
                OperatorFacts::derived_source(k, d, false),
            ) != &null {
                return true
            }
        }

        return false
    }

    /// `x` declares an alias named as associated type `ta`.
    priv fn _declares_alias(self, x: *Type, ta: *Declarations::TypeAliasDecl) -> bool {
        var cands: [*Decl]
        var *imms?         = self.sc->ctx->get_imm_table()
        self.ml.lookup(
            x,
            DeclName::ident(unwrap!(imms)->intern_ident_copy(self.tu.decl_name(ta))),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *a? = dyn_cast<Declarations::TypeAliasDecl>(cands[i])
            if a != &null && !a->is_associated {
                return true
            }
        }

        return false
    }

    /// Method requirement `m` as conformer `x` would declare it, with an
    /// empty body: `pub fn area(const self) -> i32 { }`. `Self` and the
    /// interface's parameters are spelled as `x` binds them.
    priv fn _stub_text(self,
                       m:     *Declarations::FunctionDecl,
                       x:     *Type,
                       iface: *Type?,
                       idecl: *Declarations::InterfaceDecl) -> string {
        var *ctx? = NameLookup::ctx_of(m)
        var s     = "pub "
        if m->abi == Declarations::AbiKind::Static {
            s += "static "
        }

        s += "fn " + self._req_name(m) + "("
        var k: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) {
                continue
            }

            if k > 0 {
                s += ", "
            }

            k += 1
            if p->is_self {
                s += if (p->is_const) => ("const self") else => ("self")
                continue
            }

            s += param_mode_prefix(p->mode)
            if p->is_const {
                s += "const "
            }

            var pn = unwrap!(ctx)->get_spelling(p->name)
            if pn.size() == 0 {
                pn = f"p{i}"
            }

            s += pn + ": " + self.tu.str(
                self._as_conformer(p->type_, x, iface, idecl, m, m),
            )
        }

        s += ")"
        if m->return_type != &null {
            var rt = self.tu.str(
                self._as_conformer(m->return_type, x, iface, idecl, m, m),
            )

            if rt.size() > 0 && rt != "void" {
                s += " -> " + rt
            }
        }

        return s + " { }"
    }

    /// Every record instance in `t`, its arguments included (`Vec<Box<M>>`).
    priv fn _check_type(self, t: *Type?, at: SourceRange, depth: u32) {
        if t == &null || depth > 16 {
            return
        }

        var *c? = self._canon(t)
        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return
        }

        match c->kind {
            case TypeKind::PointerType {
                self._check_type(cast<PointerType>(c)->pointee, at, depth + 1)
            } case TypeKind::CXXLValueRefType {
                self._check_type(
                    cast<CXXLValueRefType>(c)->referee,
                    at,
                    depth + 1,
                )
            } case TypeKind::CXXRValueRefType {
                self._check_type(
                    cast<CXXRValueRefType>(c)->referee,
                    at,
                    depth + 1,
                )
            } case TypeKind::NullableType {
                var *inner = cast<NullableType>(c)->inner
                if self._atomics.argument(unwrap!(c), inner, at, self._writing) {
                    return
                }

                self._check_type(inner, at, depth + 1)
            } case TypeKind::FixedArrayType {
                self._check_type(
                    cast<FixedArrayType>(c)->element,
                    at,
                    depth + 1,
                )
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    if self._atomics.argument(r, r->args[i], at, self._writing) {
                        return
                    }

                    self._check_type(r->args[i], at, depth + 1)
                }

                // `L<i32>::P` uses L<i32>: its bounds hold, and it is homed.
                if r->outer != &null {
                    self._check_type(r->outer, at, depth + 1)
                }

                if r->decl == &null || !decl_is_instance(r->decl) {
                    return
                }

                self._atomics.instance(r, at)
                var *e? = self.sc->instances->entry_of(unwrap!(r->decl))
                if e != &null {
                    self._check_instance(e, at)
                }
            } default {
                return
            }
        }
    }

    /// `I::m(x, ...)` with x of a CONCRETE type: the call is the
    /// instantiation site, of no generic, so it carries its own row
    /// (CallExpr::witness_row). A dependent x is a bound's, and its rows come
    /// with the enclosing instance.
    priv fn _check_qualified(self, c: *CallExpr) {
        var *ch? = dyn_cast_if_present<ChainExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ch == &null || ch->steps.size() == 0 {
            return
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        if st->access_kind != ChainExpr::AccessKind::ColonColon {
            return
        }

        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            st->resolved_decl,
        )

        if f == &null || !f->is_method() || !self._owned_by_interface(f) {
            return
        }

        var ai: i32 = 0
        if c->arg_map.size() > 0 {
            ai = c->arg_map[0]
        }

        if ai < 0 || (ai as usize) >= c->args.size() {
            return
        }

        var *a = c->args[ai as usize]
        if is_null_addr(a) || a->type_ == &null {
            return
        }

        var *x? = self._object(a->type_)
        if x == &null {
            return
        }

        if isa<GenericParamType>(x) {
            self._qualified_bound(c, cast<GenericParamType>(x), f)
            return
        }

        if x->is_dependent() || x->is_instantiation_dependent() {
            return
        }

        // The requirement's DECLARING interface at the qualifier's arguments
        // (CallTyping left the qualifier on the call): `Container<i32>::get`
        // checks Box against Container<i32>, and `Sub<i32>::get` against the
        // Container instance Sub derives.
        var *home?         = (unwrap!(f->semantic_dc))->owner_decl()
        var *idecl?        = NameLookup::representative(home)
        var iface:  *Type? = null
        if c->witness_iface != &null {
            var d = Deduction(self.sc, &null)
            iface = d.declaring_instance(f, c->witness_iface)
        }

        if iface == &null {
            var empty: [*Type]
            iface = self.sc->types->record(idecl, unsafe &empty)
        }

        var *row? = self.conforms(x, iface)
        if row == &null || !row->ok {
            self._report(c->range, &null, x, iface, row)
            return
        }

        c->witness_row = row
    }

    /// `x.copy()` bound to the Copyable lang item's `copy` with x of a
    /// CONCRETE type (ChainBinding::_copyable_member binds it for any type
    /// with no member `copy`): x's type must be COPY, and the call carries
    /// its row as a qualified call does. A bounded x is its bound's.
    priv fn _check_copy_call(self, c: *CallExpr) {
        var *ch? = dyn_cast_if_present<ChainExpr>(
            self.tu.strip_parens(c->callee),
        )

        var *x? = self.tu.lang_copy_receiver(ch)
        if x == &null {
            return
        }

        self._copy_callees.push(unwrap!(ch))
        var empty: [*Type]
        var *iface? = self.sc->types->record(
            NameLookup::representative(
                self.sc->well_known->get(WellKnownType::Copyable),
            ),
            unsafe &empty,
        )

        var *row? = self.conforms(x, iface)
        if row == &null || !row->ok {
            self._report(c->range, &null, x, iface, row)
            c->poison()
            return
        }

        c->witness_row = row
    }

    /// The `x.copy` chains _check_copy_call saw as a call's callee: any
    /// other is the method named as a value.
    priv var _copy_callees: [*ChainExpr]

    /// `x.copy` with no call, x of a concrete type with no member `copy`:
    /// there is no method to name, only the copy constructor a call runs.
    /// A call is visited before its callee, so a callee is known by then.
    priv fn _check_copy_value(self, e: *Expr) {
        var *ch? = dyn_cast<ChainExpr>(e)
        var *x?  = self.tu.lang_copy_receiver(ch)
        if x == &null {
            return
        }

        for var i: usize = 0; i < self._copy_callees.size(); ++i {
            if self._copy_callees[i] == ch {
                return
            }
        }

        var xs = self.tu.str(x)
        var b = self.sc->diag->report(
            DiagID::SC378E,
            unwrap!(ch)->range.start,
            f"'copy' on a '{xs}' is its copy constructor, which is not a value; call it, as 'x.copy()'",
        )

        b.first(unwrap!(ch)->range)
        b.emit()
        unwrap!(ch)->poison()
    }

    /// `I<A>::m(c, ...)` with c a bounded parameter: the bound the call goes
    /// through is the one whose `m` is the qualifier's. With `C impl
    /// Container<i32> + Container<bool>`, `Container<bool>::get(c, 0)` is
    /// the second, and the call keeps it (CallExpr::witness_iface) for
    /// ExtensionLowering. No such bound is an error here: the first bound
    /// with an `m` would type, and spell a witness the call did not name.
    priv fn _qualified_bound(self,
                             c: *CallExpr,
                             g: *GenericParamType,
                             f: *Declarations::FunctionDecl) {
        if c->witness_iface == &null {
            return
        }

        var d      = Deduction(self.sc, &null)
        var *want? = d.declaring_instance(f, c->witness_iface)
        if want == &null {
            return
        }

        var it = self.sc->bounds.find((if (g->owner != null) => (unwrap!(g->owner) as usize) else => (0 as usize)) as u64)
        if it != self.sc->bounds.end() {
            var *_set = &it->second
            for var i: usize = 0; i < _set->impl_constraints.size(); ++i {
                var *b   = _set->impl_constraints[i]
                var *id? = dyn_cast<NamedIdentExpr>(b->lhs)
                if id == &null {
                    continue
                }

                var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                    id->resolved_decl,
                )

                if gp == &null || gp->index != g->param_index {
                    continue
                }

                if NameLookup::representative(gp->owner) != NameLookup::representative(
                    g->owner,
                ) {
                    continue
                }

                if is_null_addr(b->rhs) || b->rhs->canonical == &null {
                    continue
                }

                var *t? = canon_unqual(b->rhs->canonical)
                if d.declaring_instance(f, t) == want {
                    c->witness_iface = t
                    return
                }
            }
        }

        var xs = self.tu.str(g)
        var is = self.tu.str(c->witness_iface)
        var r = self.sc->diag->report(
            DiagID::SC155E,
            c->range.start,
            f"no bound on '{xs}' provides '{is}::{self._req_name(f)}'; bound it 'impl {is}'",
        )

        r.first(c->range)
        r.note(f->range.start, f"'{self._req_name(f)}' is required here")->child_first(
            f->range,
        )

        r.emit()
        c->poison()
    }

    /// The object a value of type `t` is: through a C++ reference, unqualified.
    priv fn _object(self, t: *Type?) -> *Type? {
        var *c? = self._canon(t)
        if c == &null {
            return &null
        }

        if isa<CXXLValueRefType>(c) {
            return canon_unqual(cast<CXXLValueRefType>(c)->referee)
        }

        if isa<CXXRValueRefType>(c) {
            return canon_unqual(cast<CXXRValueRefType>(c)->referee)
        }

        return c
    }

    /// ## the instantiation site

    /// In a value of traverse_value_forms.
    priv var _apart: bool = false
    /// The last range the visitor passed: where a use with no range of its
    /// own (a canonical reached without a written node) is checked when no
    /// written use of the instance follows, instead of not at all (D4).
    priv var _cur_at: SourceRange = SourceRange::invalid()
    /// Roots whose chain already reported the depth limit: one error per
    /// use, however many branches of its chain run past it.
    priv var _too_deep: [*InstanceEntry]
    priv var _indexed:  bool             = false
    /// Instances first met with no range, and the range the visitor was
    /// under: checked there if no written use came by the end of the TU.
    priv var _rangeless:    [*InstanceEntry]
    priv var _rangeless_at: [SourceRange]
    /// Member-template walks on one receiver, still owed (_use_on).
    priv var _owed: [_OwnerUse]
    /// The walk in progress: whose reach it records, and for which receiver
    /// (usize::MAX: for every one).
    priv var _into:    *InstanceEntry? = null
    priv var _into_at: usize           = usize::MAX
    /// _ask_tests's worklist: each instance the taken branches name, once.
    /// While `_asking`, _reach_uses queues here and makes nothing live.
    priv var _asked:  [*InstanceEntry]
    priv var _asking: bool             = false
    /// A test in an instance's body is being decided, not a clause that
    /// chooses an overload (_constraint_vp_at).
    priv var _in_body: bool = false
    /// Instances with no `T impl I` test in their body or below it.
    priv var _testless: llvm::DenseSet<u64>
    /// What _judge_atomics has judged, a call and its receiver's type.
    priv var _judged: llvm::DenseSet<u64>
    /// Generic functions with no specialization (instance_body).
    priv var _unspecialized: llvm::DenseSet<u64>

    /// `e` is used at `site`: a root of the discovery fixpoint. Its bounds
    /// are checked here, once for the build: a non-conforming instance is
    /// reported at its first use, however many times it is named, and
    /// what its body reaches is walked by discover.
    /// `pick<i32>` read as a value (ExprTyper::generic_fn_value_type typed
    /// it as the instance's fn pointer, by substitution only): the instance
    /// is named here, as a call's is by CallTyping, so its `impl` bounds are
    /// checked at the use and EmitPlan homes it. Unchecked, a bound the
    /// argument does not meet failed only in clang, as an "address of
    /// overloaded function" error. A callee is never typed (CallTyping
    /// binds it untyped), so a node with a fn type here is a value use.
    priv fn _check_fn_value(self, e: *Expr) {
        var *ie? = self._fn_value_instance(e)
        self._check_instance(ie, e->range)
        self._use_on(ie, self._value_receiver(e), e->range)
    }

    /// The type member `e` is read from: `Box<i32>::make<f64>`'s `::` step
    /// names the record itself.
    priv fn _value_receiver(self, e: *Expr) -> *Type? {
        var *ch? = dyn_cast<ChainExpr>(e)
        if ch != &null && ch->steps.size() > 0 {
            var *t? = ch->steps.get(ch->steps.size() - 1)->through
            if t != &null {
                return t
            }
        }

        return self._chain_receiver(e)
    }

    /// The instance of a generic function that `e` names as a value; null for
    /// any other expression, and where its arguments are still dependent.
    priv fn _fn_value_instance(self, e: *Expr) -> *InstanceEntry? {
        if e->type_ == &null
            || unwrap!(e->type_)->canonical == &null
            || unwrap!(canon_unqual(unwrap!(e->type_)->canonical))->kind != TypeKind::FunctionPointerType {
            return &null
        }

        var d:  *Decl?                                    = null
        var gl: unsafe *FrozenList<ChainType::GenericArg> = &null
        if e->kind == ExprKind::NamedIdentExpr {
            var *name = cast<NamedIdentExpr>(e)
            d  = name->resolved_decl
            gl = unsafe &name->generic_args
            if d == &null && name->candidate_cell != &null && unwrap!(name->candidate_cell)->size() == 1 {
                d = unwrap!(name->candidate_cell)->get(0)
            }
        } else if e->kind == ExprKind::ChainExpr {
            // `m::pick<i32>`: ChainBinding binds the last step, as one decl
            // or as a one-candidate cell.
            var *ch = cast<ChainExpr>(e)
            if ch->steps.size() == 0 {
                return &null
            }

            var *st = ch->steps.get(ch->steps.size() - 1)
            d  = st->resolved_decl
            gl = unsafe &st->generic_args
            if d == &null && st->candidate_cell != &null && unwrap!(st->candidate_cell)->size() == 1 {
                d = unwrap!(st->candidate_cell)->get(0)
            }

            if d == &null && st->name != &null {
                d = unwrap!(st->name)->resolved_decl
            }
        }

        if d == &null || gl == &null || gl->size() == 0 || !isa<Declarations::FunctionDecl>(d) {
            return &null
        }

        var *f = cast<Declarations::FunctionDecl>(d)
        if f->is_method() || f->generic_params.size() != gl->size() {
            return &null
        }

        var args: [*Type]
        for var i: usize = 0; i < gl->size(); ++i {
            var *ga = gl->get(i)
            if is_null_addr(ga->ty) || ga->ty->canonical == &null {
                return &null
            }

            var *t? = ga->ty->canonical
            if unwrap!(t)->is_dependent() || unwrap!(t)->is_instantiation_dependent() {
                return &null // a generic body's `pick<T>`: its own instances bind T.
            }

            args.push(unwrap!(t))
        }

        return GenericArgs::instance(
            self.sc,
            NameLookup::representative(f),
            unsafe &args,
        )
    }

    priv fn _check_instance(self, e: *InstanceEntry?, site: SourceRange) {
        if e == &null {
            return
        }

        if self._apart {
            self._bounds_met(unwrap!(e), site)
            return
        }

        if e->depth > 0 {
            self.sc->instances->note_reuse(
                e,
                if (site.start.is_valid()) => (site) else => self._cur_at,
            )

            self._recheck(e, site)
            return
        }

        if !site.start.is_valid() {
            // A written use usually follows (`var b = Box<M>(...)` visits the
            // decl's inferred type before its initializer): wait for it, and
            // fall back to the enclosing range at the end of the TU (run).
            if self._cur_at.start.is_valid() {
                self._rangeless.push(e)
                self._rangeless_at.push(self._cur_at)
            }

            return
        }

        if !self.sc->instances->mark_live(
            e,
            site,
            &null,
            SourceRange::invalid(),
        ) {
            return
        }

        self._check_bounds(e)
    }

    /// Fill live `e`'s rows from its primary's `impl` bounds, reporting at
    /// its use (InstanceEntry::use_at, a reached one's root's) a bound its
    /// argument does not meet. False when one did not: such an instance's
    /// body is not walked (it is marked walked here). The rows found are
    /// unioned into the instance's program-wide list (add_rows, D7).
    priv fn _check_bounds(self, e: *InstanceEntry) -> bool {
        self._check_selection(e)
        self._check_dynamic_layout(e)
        var rows: [*ConformanceRow]
        var ok                      = self._bound_rows(e, e->use_at, e, &rows)
        if !ok {
            rows.clear()
            self.sc->instances->set_checked(e)
            self.sc->instances->mark_failed(e)
        }

        self.sc->instances->add_rows(e, &rows)
        if ok {
            self._check_param_base_args(e)
            self._check_facts(e)
            self._check_reuse(e)
        }

        return ok
    }

    /// A generic body's transfer of a `T` value (or a `xs...` expansion)
    /// that a later read of the binding follows (FunctionDecl::
    /// move_reuse_site, MoveCheck): the pattern leaves it a copy, since one
    /// C++ template serves every instance and the category is the
    /// instance's. At an instance whose value cannot be copied it is a use
    /// after move (Doc: Ownership): reported here, at the instance's use
    /// with its chain (Compiler/Spec/Generics.md#instance-diagnostics), not left to clang as a deleted copy
    /// constructor. A record instance asks each of its methods.
    priv fn _check_reuse(self, e: *InstanceEntry?) {
        if e == &null || e->primary == &null || !e->use_at.start.is_valid() {
            return
        }

        var *prim? = e->primary
        if isa_and_present<Declarations::FunctionDecl>(prim) {
            var *h = self._reuse_home(
                cast<Declarations::FunctionDecl>(unwrap!(prim)),
            )

            if h->move_reuse_site.size() == 0 && h->binder_write_site.size() == 0 {
                return
            }

            var d = Deduction(self.sc, &null)
            d.bind_instance_args(prim, e->args, false)
            self._bind_pack(&d, e, prim)
            self._reuse_in(e, h, &d, prim)
            return
        }

        if e->decl == &null {
            return
        }

        var ms   = self._methods_of(prim)
        var *rt? = self.sc->types->record(e->decl, unsafe &e->args)
        for var k: usize = 0; k < ms.size(); ++k {
            if is_null_addr(ms[k]) {
                continue
            }

            var *h = self._reuse_home(ms[k])
            if h->move_reuse_site.size() == 0 && h->binder_write_site.size() == 0 {
                continue
            }

            var d = Deduction(self.sc, &null)
            if rt != &null {
                d.bind_from_record(rt)
            }

            // A member whose `requires` is false here is dropped from this
            // instance by C++ (its trailing clause, Speller::member_requires),
            // so its body never runs as this instance: a reuse in it is no
            // use after move (vector.k's resize(n, value) on [Mv]).
            if self._requires_false_at(ms[k], &d) {
                continue
            }

            self._reuse_in(e, h, &d, &null)
        }
    }

    /// Whether record instance `rt` has no member `m`: its `requires`
    /// is known false there, a value predicate or an `impl` conjunct. C++
    /// drops such a member (Speller::member_requires), so what its body
    /// uses is no use of the instance.
    pub fn dropped_at(self, m: *Declarations::FunctionDecl, rt: *Type?) -> bool {
        if rt == &null || m->requires_clause == &null || m->generic_params.size() > 0 {
            return false
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(rt)
        if self._requires_false_at(m, &d) {
            return true
        }

        return self._impl_blocker(m, rt, &d).bound != &null
    }

    /// True when one of `f`'s `requires` value predicates is known false
    /// under `d`; an undecidable one does not count.
    priv fn _requires_false_at(self, f: *Declarations::FunctionDecl, d: *Deduction) -> bool {
        return self._requires_blocker(f, d).known
    }

    /// Method `f` has a `requires` clause that is decidably false for the
    /// concrete record `x`, or a `P impl I` in it that `x`'s argument
    /// does not meet: the instance has no such member.
    priv fn _dropped_from(self, f: *Declarations::FunctionDecl, x: *Type?) -> bool {
        if self.ext_value_false(f, x) {
            return true
        }

        if f->requires_clause == &null || f->generic_params.size() > 0 || !f->is_method() {
            return false
        }

        var *c? = canon_unqual(x)
        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return false
        }

        var d = Deduction(self.sc, &null)
        if decl_extension_of(f) == &null {
            d.bind_from_record(c)
        } else if !d.bind_from_extension(f, c) {
            return false
        }

        if self._requires_blocker(f, &d).known {
            return true
        }

        return self._impl_blocker(f, c, &d).bound != &null
    }

    /// A value predicate of the clause of the extension `f` is in is known
    /// false for receiver `x`, so `x` has no such member.
    pub fn ext_value_false(self, f: *Declarations::FunctionDecl?, x: *Type?) -> bool {
        var *req? = self._ext_clause_of(f)
        if req == &null || x == &null || x->is_dependent() || x->is_instantiation_dependent() {
            return false
        }

        var d = Deduction(self.sc, &null)
        return d.bind_from_extension(f, x) && self._clause_blocker(req, &d).known
    }

    /// `f` does not exist for receiver `x` by a value predicate known false
    /// there, of its extension's clause or of its own.
    pub fn value_dropped(self, f: *Declarations::FunctionDecl, x: *Type?) -> bool {
        if self.ext_value_false(f, x) {
            return true
        }

        if f->requires_clause == &null || f->generic_params.size() > 0 || x == &null {
            return false
        }

        var *c? = canon_unqual(x)
        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return false
        }

        var d = Deduction(self.sc, &null)
        if decl_extension_of(f) == &null {
            d.bind_from_record(c)
        } else if !d.bind_from_extension(f, c) {
            return false
        }

        return self._requires_blocker(f, &d).known
    }

    /// _requires_false_at, and the type whose missing copy (or move) made
    /// the clause false, when one predicate names it.
    priv fn _requires_blocker(self, f: *Declarations::FunctionDecl, d: *Deduction) -> PredFalse {
        if f->requires_clause == &null || f->generic_params.size() > 0 {
            return PredFalse{}
        }

        return self._clause_blocker(f->requires_clause, d)
    }

    /// The first value predicate of clause `req` known false under `d`.
    priv fn _clause_blocker(self, req: *Expr?, d: *Deduction) -> PredFalse {
        var out          = PredFalse{}
        var vps: [*Expr]
        self._value_preds(req, &vps)
        var *q = &self.sc->open_rows
        var m  = q->mark()
        for var i: usize = 0; i < vps.size(); ++i {
            out = self._pred_false(vps[i], d, 0, self._values_decidable(vps[i]))
            if out.known {
                q->forget(m)
                return out
            }
        }

        q->keep(m)
        return out
    }

    /// Value predicate `p` known false under `d`. Beyond _vp: the
    /// transfer facts (_transfer_pred_false), and a disjunction of false
    /// sides, which is how a container's copy guards its recursive case
    /// (`(!__builtin_is_complete<T>()) || __builtin_is_constructible<T,
    /// const T>()`, vector.k): at a concrete, complete T the first side is
    /// false and the second decides.
    priv fn _pred_false(self,
                        p:      *Expr?,
                        d:      *Deduction,
                        depth:  u32,
                        values: bool = false) -> PredFalse {
        var out = PredFalse{}
        if p == &null || depth > 64 {
            return out
        }

        var v = self._vp(p, d, 0, values)
        if v.known && v.v == 0 {
            out.known = true
            return out
        }

        // _vp noted what `p` rests on; the parts read again below add nothing
        var *q = &self.sc->open_rows
        var m  = q->mark()
        out = self._parts_false(p, d, depth, values)
        q->forget(m)
        return out
    }

    /// _pred_false for a predicate _vp does not find false
    priv fn _parts_false(self, p: *Expr?, d: *Deduction, depth: u32, values: bool) -> PredFalse {
        var out = PredFalse{}
        var *x? = self.tu.strip_parens(p)
        var *t? = self._transfer_pred_false(x, d)
        if t != &null {
            out.known   = true
            out.blocker = t
            return out
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b != &null
            && (b->op_token.kind == TokenKind::OpPipePipe || b->op_token.kind == TokenKind::KwOr) {
            var l = self._pred_false(b->lhs, d, depth + 1, values)
            if !l.known {
                return out
            }

            var r = self._pred_false(b->rhs, d, depth + 1, values)
            if r.known && r.blocker == &null {
                r.blocker = l.blocker
            }

            return r
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null
            && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot)
            && self._complete_pred_true(u->operand, d) {
            out.known = true
        }

        return out
    }

    /// `__builtin_is_complete<X>()` known true under `d`: X is a concrete
    /// Kairo record. One is complete wherever an instance's member is judged
    /// (a body, not the record's own definition, the case the predicate
    /// guards); an imported record may be only declared, so it stays
    /// unknown.
    priv fn _complete_pred_true(self, p: *Expr, d: *Deduction) -> bool {
        var *c? = dyn_cast_if_present<CallExpr>(self.tu.strip_parens(p))
        if c == &null || c->args.size() != 0 {
            return false
        }

        var *callee? = callee_decl(c)
        if callee == &null || self.tu.decl_name(callee) != "__builtin_is_complete" {
            return false
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ni == &null || ni->generic_args.size() != 1 {
            return false
        }

        var *t? = self._subst(ni->generic_args.get(0)->ty, d)
        if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
            return false
        }

        var *rd? = self.tu.record_decl(canon_unqual(t))
        return rd != &null && !decl_is_imported(NameLookup::representative(rd))
    }

    /// The `@copy` constructor record type `rt`'s declaration declares,
    /// when its `requires` is known false at `rt`, and the type argument
    /// whose copy it needed: C++ drops that constructor from the instance
    /// (Speller::member_requires), so the instance has no copy although
    /// ClassLifecycle, reading the declaration, calls it COPY (`[Mv]`).
    /// MoveCheck asks at each copy of an lvalue.
    pub fn dropped_copy(self, rt: *Type?) -> DroppedCopy {
        var out = DroppedCopy{}
        var *c? = canon_unqual(rt)
        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return out
        }

        var *rd? = self.tu.record_decl(c)
        if rd == &null || decl_is_imported(NameLookup::representative(rd)) {
            return out
        }

        var ms = self._methods_of(
            NameLookup::representative(self.tu.pattern_of(rd)),
        )

        for var k: usize = 0; k < ms.size(); ++k {
            var *m = ms[k]
            if is_null_addr(m)
                || m->transfer != Declarations::TransferKind::Copy
                || m->requires_clause == &null
                || m->body_kind == Declarations::FnBodyKind::Delete {
                continue
            }

            var d = Deduction(self.sc, &null)
            d.bind_from_record(c)
            var why = self._requires_blocker(m, &d)
            if why.known {
                out.ctor    = m
                out.element = why.blocker
                return out
            }

            var ib = self._impl_blocker(m, c, &d)
            if ib.bound != &null {
                out.ctor    = m
                out.element = ib.x
                return out
            }
        }

        return out
    }

    /// `__builtin_is_constructible<X, const X>()` (or `<X, X>`) known false
    /// under `d`: X cannot be copied (or neither copied nor moved). The
    /// copy/move form is what a container member's `requires` spells, and
    /// the one the move check has to agree with C++ on.
    ///
    /// ### Returns
    /// X then, else null.
    priv fn _transfer_pred_false(self, p: *Expr?, d: *Deduction) -> *Type? {
        var *c? = dyn_cast_if_present<CallExpr>(self.tu.strip_parens(p))
        if c == &null || c->args.size() != 0 {
            return &null
        }

        var *callee? = callee_decl(c)
        if callee == &null || self.tu.decl_name(callee) != "__builtin_is_constructible" {
            return &null
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ni == &null || ni->generic_args.size() != 2 {
            return &null
        }

        var *a0  = ni->generic_args.get(0)->ty
        var *a1  = ni->generic_args.get(1)->ty
        var *t0? = self._subst(a0, d)
        var *t1? = self._subst(a1, d)
        if t0 == &null || t1 == &null || canon_unqual(t0) != canon_unqual(t1) {
            return &null
        }

        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            canon_unqual(t0),
            "ConformanceChecking",
        )

        if f.copyable != LifecycleTri::No {
            // X's declaration says COPY, but its own instance may have lost
            // its copy the same way (`[[Mv]]`): ask it in turn. The type
            // arguments only get smaller, so this ends.
            if a1->is_const() && self.dropped_copy(t0).ctor != &null {
                return canon_unqual(t0)
            }

            return &null
        }

        if a1->is_const() || f.movable == LifecycleTri::No {
            return canon_unqual(t0)
        }

        return &null
    }

    priv fn _reuse_home(self, f: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        var unsafe *d                                 = f->definition()
        var        home: *Declarations::FunctionDecl? = unsafe (d as *Declarations::FunctionDecl?)
        return if (home != null) => (unwrap!(home)) else => f
    }

    /// `h`'s demoted transfers at instance `e` (`d` its bindings;
    /// `prim` the generic function, whose pack's elements are `e`'s
    /// trailing arguments, or null for a record's method).
    priv fn _reuse_in(self,
                      e:    *InstanceEntry,
                      h:    *Declarations::FunctionDecl,
                      d:    *Deduction,
                      prim: *Decl?) {
        self._binder_writes_in(e, h, d)
        for var i: usize = 0; i < h->move_reuse_site.size() && i < h->move_reuse_read.size(); ++i {
            var *site = h->move_reuse_site[i]
            var *read = h->move_reuse_read[i]
            if is_null_addr(site) || is_null_addr(read) {
                continue
            }

            // Not both in this instance, or, where Kairo cannot tell, left
            // to C++, which refuses the copy.
            if self.site_ruled_out(site as usize as u64, d) != 0
                || self.site_ruled_out(read as usize as u64, d) != 0 {
                continue
            }

            var bad: *Type? = null
            var elem        = self._is_pack_element(site, prim)
            if isa<PackExpansionExpr>(site) {
                bad = self._reuse_pack_element(cast<PackExpansionExpr>(site), d)
            } else if elem {
                bad = self._uncopyable_pack_elem(
                    d,
                    dyn_cast_if_present<GenericParamType>(
                        canon_unqual(site->type_),
                    ),
                )
            } else if site->type_ != &null {
                var *t? = d->substitute(canon_unqual(site->type_))
                if t != &null && !t->is_dependent() && !t->is_instantiation_dependent() {
                    // A copy C++ drops from the instance (`[Mv]`) is no copy:
                    // the instance moves where it must (MoveCheck::_instance_move).
                    // A `T?` copies where its T does.
                    var *v? = self.tu.strip_nullables(t)
                    if lifecycle_of(self.sc)->facts_of_type(v).copyable == LifecycleTri::No
                        || self.dropped_copy(v).ctor != &null {
                        bad = canon_unqual(t)
                    }
                }
            }

            if bad == &null {
                continue
            }

            // A transfer out of a const place (MoveCheck::_instance_copy): it
            // copies, and this instance's value cannot be copied. A generic
            // function's only: a record instance asks every method, and C++
            // instantiates only the ones a program uses.
            // So does a `??` out of a place it cannot move from, whose
            // `read` is the `??` (MoveCheck::_take_by_instance).
            var *co?  = dyn_cast<BinaryOperatorExpr>(read)
            var taken = co != &null && (co->lhs == site || co->rhs == site)
            // An element behind a pointer (MoveCheck::_dependent_transfer),
            // whose `read` is its base: a copy too, so it is one of the reports
            // a record instance leaves to C++.
            var unowned = !taken && read != site && element_base(site) != &null
            if (read == site || taken || unowned) && prim == &null {
                continue
            }

            if unowned {
                var cn  = self.tu.spelled(site)
                var cts = self.tu.str(bad)
                var cin = self.inst_name(e)
                var ub = self.sc->diag->report(
                    DiagID::SC373E,
                    e->use_at.start,
                    f"cannot move a value of type '{cts}' out of '{cn}' in '{cin}': it is reached through a pointer or a reference",
                )

                ub.first(e->use_at, f"'{cin}' is instantiated here")
                ub.note(
                    site->range.start,
                    "the transfer here would leave the object moved-from for every other reader of it; copy it, borrow it, or hand it off with 'std::move(...)'",
                )->child_first(site->range)

                self.chain_notes(&ub, e)
                ub.emit()
                continue
            }

            if taken {
                bad = canon_unqual(self.tu.strip_nullables(bad))
            }

            if read == site || taken {
                var cn  = self.tu.spelled(site)
                var cts = self.tu.str(bad)
                var cin = self.inst_name(e)
                var why = if (elem) => (f"'{cn}' is an element of a pack, which a transfer copies")
                          else => (f"'{cn}' is const, so the transfer cannot move it")
                if taken {
                    why = f"'??' takes the value out of '{cn}', which it cannot move from here"
                }

                var cb = self.sc->diag->report(
                    DiagID::SC182E,
                    e->use_at.start,
                    f"cannot copy a value of type '{cts}' in '{cin}': {why}",
                )

                cb.first(e->use_at, f"'{cin}' is instantiated here")
                cb.note(
                    site->range.start,
                    f"'{cn}' is copied here, as a '{cts}'",
                )->child_first(site->range)

                self.chain_notes(&cb, e)
                if !taken {
                    self._offer_generic_copy(&cb, site, bad, cn, cts)
                }

                cb.emit()
                continue
            }

            // The storage moved from, as written at the transfer (`*p`); a
            // pack's site is its expansion, so its read names the pack.
            var nm = self.tu.spelled(
                if (isa<PackExpansionExpr>(site)) => (read) else => site,
            )

            var ts   = self.tu.str(bad)
            var inst = self.inst_name(e)
            var b = self.sc->diag->report(
                DiagID::SC052E,
                e->use_at.start,
                f"'{nm}' is used after being moved in '{inst}': '{ts}' cannot be copied, so the transfer moves it",
            )

            b.first(e->use_at, f"'{inst}' is instantiated here")
            b.note(site->range.start, f"'{nm}' was moved here, as a '{ts}'")->child_first(
                site->range,
            )

            b.note(read->range.start, "and used again here")->child_first(
                read->range,
            )

            self.chain_notes(&b, e)
            b.emit()
        }
    }

    /// The note for a `T` value (`site`, spelled `cn`) that the instance's
    /// type `bad` cannot copy implicitly but copies with `copy()`: the two
    /// edits, at the `T` the user declared.
    priv fn _offer_generic_copy(self,
                                b:         *DiagBuilder,
                                site:      *Expr,
                                bad:       *Type?,
                                const cn:  string,
                                const cts: string) {
        var *p? = self.tu.param_decl(site->type_)
        if p == &null || self.copy_method(bad) == &null || decl_in_library(p->owner) {
            return
        }

        var t = self.tu.decl_name(p)
        b->note(
            p->range.start,
            f"'{cts}' copies with 'copy()': write 'copy({cn})' and bound '{t}' by 'Copyable' (beside another bound: 'requires {t} impl Copyable')",
        )->child_first(p->range)
    }

    /// `h`'s writes to a plain binder whose mode the instance decides
    /// (FunctionDecl::binder_write_site): at instance `e`, whose binder type
    /// cannot be copied, the binder borrows its element read-only
    /// (control-flow.mdx, Loop binders), and each write is refused here
    /// rather than left to clang as a write through `const T&`.
    priv fn _binder_writes_in(self,
                              e: *InstanceEntry,
                              h: *Declarations::FunctionDecl,
                              d: *Deduction) {
        for var i: usize = 0; i < h->binder_write_site.size() && i < h->binder_write_of.size(); ++i {
            var *site = h->binder_write_site[i]
            var *vd? = dyn_cast<Declarations::VariableDecl>(
                h->binder_write_of[i],
            )

            if is_null_addr(site) || vd == &null || vd->type_ == &null {
                continue
            }

            if self.site_ruled_out(site as usize as u64, d) != 0 {
                continue
            }

            var *t? = d->substitute(canon_unqual(vd->type_))
            if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
                continue
            }

            if lifecycle_of(self.sc)->facts_of_type(t).copyable != LifecycleTri::No
                && !cannot_copy(self.sc, t)
                && self.dropped_copy(t).ctor == &null {
                continue
            }

            var nm   = self.sc->ctx->get_spelling(vd->name)
            var ts   = self.tu.str(canon_unqual(t))
            var inst = self.inst_name(e)
            var b = self.sc->diag->report(
                DiagID::SC071E,
                e->use_at.start,
                f"cannot change '{nm}' in '{inst}': it borrows its element, because '{ts}' cannot be copied",
            )

            b.first(e->use_at, f"'{inst}' is instantiated here")
            b.note(site->range.start, f"'{nm}' is changed here")->child_first(
                site->range,
            )

            b.note(
                vd->name.range.start,
                f"the binder '{nm}' copies its element where its type can be copied and borrows it, read-only, where it cannot; bind a local to change a copy, or in a 'for', bind '*{nm}' to change the element in place",
            )->child_first(vd->name.range)

            self.chain_notes(&b, e)
            b.emit()
        }
    }

    /// The first element of the pack `x` expands that cannot be copied at
    /// the instance `d` binds, or null: the generic function's own pack, or
    /// its class's in a method.
    priv fn _reuse_pack_element(self, x: *PackExpansionExpr, d: *Deduction) -> *Type? {
        var *opd? = self.tu.strip_parens(x->operand)
        if opd == &null || !isa<NamedIdentExpr>(opd) {
            return &null
        }

        var *pd? = dyn_cast_if_present<Declarations::ParamDecl>(
            cast<NamedIdentExpr>(opd)->resolved_decl,
        )

        return self._uncopyable_pack_elem(d, param_type_pack_param(pd))
    }

    /// The position in an instance's arguments of generic function
    /// `prim`'s type pack (after an extension's own parameters), or
    /// usize(-1) when it has none. The pack's elements run from there to
    /// the end of the arguments, which holds only for a pack that is the
    /// last generic parameter: a misplaced_pack is SC116E at the
    /// declaration and gets usize(-1) here.
    priv fn _pack_arg_start(self, prim: *Decl?) -> usize {
        var gps = decl_generic_params(prim)
        var n   = gps.size()
        if n == 0
            || is_null_addr(gps[n - 1])
            || !gps[n - 1]->is_pack
            || misplaced_pack(gps) != &null {
            return usize::MAX
        }

        var k = n - 1

        var *xd? = decl_extension_of(prim)
        if xd != &null {
            k += decl_generic_params(xd).size()
        }

        return k
    }

    /// The arguments instance `e` gives `prim`'s parameter `gp`, appended to
    /// `out`: its one argument, or every element of a type pack, since a
    /// pack's bound holds for each element. A dependent element (a pack
    /// forwarded from a generic body) is left out: the forwarding body's
    /// own bounds answer for it (R051E at the definition).
    priv fn _bound_args(self,
                        e:    *InstanceEntry,
                        prim: *Decl,
                        gp:   *Declarations::GenericParamDecl,
                        out:  *[*Type]) {
        if !gp->is_pack {
            var *x? = self._arg_of(e, prim, gp)
            if x != &null {
                out->push(unwrap!(x))
            }

            return
        }

        var k = self._pack_arg_start(prim)
        if k == usize::MAX {
            return
        }

        for var j: usize = k; j < e->args.size(); ++j {
            var *a? = e->args[j]
            if a != &null && !unwrap!(a)->is_dependent() {
                var *c? = canon_unqual(a)
                if c != &null {
                    out->push(unwrap!(c))
                }
            }
        }
    }

    /// `prim`'s type pack bound in `d` to its elements at instance `e`, so
    /// a type that expands it (`Outcome<i32, E...>`) substitutes.
    /// bind_instance_args without packs binds the pack's parameter as one type, which is
    /// left as it is: this adds the pack row beside it.
    priv fn _bind_pack(self, d: *Deduction, e: *InstanceEntry, prim: *Decl?) {
        var k = self._pack_arg_start(prim)
        if k == usize::MAX {
            return
        }

        var gps  = decl_generic_params(prim)
        var *pr? = NameLookup::representative(prim)
        for var i: usize = 0; i < gps.size(); ++i {
            if is_null_addr(gps[i]) || !gps[i]->is_pack {
                continue
            }

            d->open_pack(pr, gps[i]->index)
            for var j: usize = k; j < e->args.size(); ++j {
                d->push_pack(pr, gps[i]->index, e->args[j])
            }
        }
    }

    /// `site` is an element of `prim`'s own type pack (a `for a in args`
    /// binder over `...args: T`): its type is the pack, bare.
    priv fn _is_pack_element(self, site: *Expr, prim: *Decl?) -> bool {
        if prim == &null || site->type_ == &null {
            return false
        }

        var *g? = dyn_cast_if_present<GenericParamType>(
            canon_unqual(site->type_),
        )

        return g != &null
            && g->is_pack
            && NameLookup::representative(g->owner) == NameLookup::representative(
                prim,
            )
    }

    /// The first element `d` gives type pack `g` that cannot be copied, or
    /// null.
    priv fn _uncopyable_pack_elem(self, d: *Deduction, g: *GenericParamType?) -> *Type? {
        var els: [*Type]
        if g == &null
            || !d->pack_elems(
                NameLookup::representative(g->owner),
                g->param_index,
                &els,
            ) {
            return &null
        }

        for var j: usize = 0; j < els.size(); ++j {
            var *a = els[j]
            if is_null_addr(a) || a->is_dependent() {
                continue
            }

            if lifecycle_of(self.sc)->facts_of_type(a).copyable == LifecycleTri::No {
                return canon_unqual(a)
            }
        }

        return &null
    }

    /// Instances another TU (or an earlier use here) made live, already
    /// checked once for the build, that THIS TU uses directly: their bounds
    /// asked again against what this TU can see (Compiler/Spec/Interfaces.md#program-wide-rows-per-tu-visibility, the per-TU
    /// filter), reported at this use with no chain: it is a root here.
    /// Once per instance per TU. Not for an instance that failed where it
    /// became live (reported there, D6), and not for a reached one: a
    /// reached instance's rows are implied by its root's bounds, which its
    /// root's own use checks here.
    priv var _rechecked: [*InstanceEntry]
    priv fn _recheck(self, e: *InstanceEntry, site: SourceRange) {
        if e->failed {
            return
        }

        var at = site
        if !at.start.is_valid() {
            at = self._cur_at
        }

        if !at.start.is_valid() {
            return
        }

        for var i: usize = 0; i < self._rechecked.size(); ++i {
            if self._rechecked[i] == e {
                return
            }
        }

        self._rechecked.push(e)
        var rows: [*ConformanceRow]
        if self._bound_rows(e, at, &null, &rows) {
            self.sc->instances->add_rows(e, &rows)
        }
    }

    /// `e`'s rows from its primary's `impl` bounds as this TU sees them,
    /// appended to `rows`; a bound not met is reported at `at`, with
    /// `chain`'s instantiation chain when non-null. False when one was not.
    priv fn _bound_rows(self,
                        e:     *InstanceEntry,
                        at:    SourceRange,
                        chain: *InstanceEntry?,
                        rows:  *[*ConformanceRow]) -> bool {
        var *prim? = e->primary
        var ok     = true
        if prim != &null {
            var *req?                     = decl_requires_clause(prim)
            var bounds: [*ConstraintExpr]
            self._impl_bounds(req, &bounds)
            for var i: usize = 0; i < bounds.size(); ++i {
                var *b   = bounds[i]
                var *gp? = self._param_named(b, prim)
                if gp == &null {
                    // `requires J::Item impl I`: the body calls through that
                    // witness too, and an importer has it from this row only
                    var *ax? = self._assoc_bound_arg(b, prim, e)
                    var *ai? = self._bound_iface(b, prim, e)
                    if ax != &null
                        && ai != &null
                        && !ai->is_dependent()
                        && !self._take_bound_row(ax, ai, b, at, chain, rows) {
                        ok = false
                    }

                    continue
                }

                // _bound_iface binds a pack to its first element only, so
                // an interface that names the pack has no one value here
                if gp->is_pack && !is_null_addr(b->rhs) && b->rhs->is_dependent() {
                    continue
                }

                var *iface? = self._bound_iface(b, prim, e)
                if iface == &null {
                    continue
                }

                var xs: [*Type]
                self._bound_args(e, prim, unwrap!(gp), &xs)
                for var j: usize = 0; j < xs.size(); ++j {
                    if !self._take_bound_row(xs[j], unwrap!(iface), b, at, chain, rows) {
                        ok = false
                    }
                }
            }

            if !self._extension_rows(e, prim, at, chain, rows) {
                ok = false
            }

            if !self._partial_rows(e, prim, at, chain, rows) {
                ok = false
            }

            // `X derives B`: the argument is B or reaches it. Checked
            // because the bound is what makes a CRTP
            // base's `&self as *X` a static_cast (CastTyping 3b), and a
            // class naming `Mixin<Other>` would otherwise compile to a cast
            // clang rejects inside the base.
            var ds: [*ConstraintExpr]
            self._derives_bounds(req, &ds)
            for var i: usize = 0; i < ds.size(); ++i {
                var *b   = ds[i]
                var *gp? = self._param_named(b, prim)
                if gp == &null {
                    continue
                }

                var *base? = self._bound_iface(b, prim, e)
                if base == &null
                    || base->is_dependent()
                    || !isa_and_present<RecordType>(canon_unqual(base)) {
                    continue
                }

                var args: [*Type]
                self._bound_args(e, prim, unwrap!(gp), &args)
                for var j: usize = 0; j < args.size(); ++j {
                    var *x = args[j]
                    if x->is_dependent() || Substitution(self.sc).derives_from(x, base) {
                        continue
                    }

                    var xs = self.tu.str(x)
                    var bs = self.tu.str(base)
                    var bd = self.sc->diag->report(
                        DiagID::SC156E,
                        at.start,
                        f"'{xs}' does not derive '{bs}'",
                    )

                    bd.first(at)
                    bd.note(b->range.start, "required by this bound")->child_first(
                        b->range,
                    )

                    if chain != &null {
                        self.chain_notes(&bd, chain)
                    }

                    bd.emit()
                    ok = false
                }
            }

            if !self._kind_bounds_ok(e, prim, at, chain) {
                ok = false
            }

            if !self._value_args_ok(e, prim, at, chain) {
                ok = false
            }

            if ok && !self._value_preds_ok(e, prim, at, chain, rows) {
                ok = false
            }

            if !self._std_hash_ok(e, prim, at, chain) {
                ok = false
            }
        }

        return ok
    }

    /// `std::hash<K>` for a Kairo record K: the default hasher a C++ hash
    /// container keyed by K names (`cxx::std::unordered_map<K, V>`). Its
    /// only definition is the specialization emitted over K's Hash row
    /// (EmitPlan::_std_hash); with no row the primary, which libc++
    /// disables for a type C++ was never told about, is what clang
    /// instantiates. So K conforms to Hash here, as a `K impl Hash` bound's
    /// argument does; a K that does not is SC162E at the use. False then.
    priv fn _std_hash_ok(self,
                         e:     *InstanceEntry,
                         prim:  *Decl,
                         at:    SourceRange,
                         chain: *InstanceEntry?) -> bool {
        if e->args.size() != 1 || isa<Declarations::FunctionDecl>(prim) || !decl_is_imported(prim) {
            return true
        }

        if !LowerTargets::is_cxx_std_hash(decl_cxx_spelling(prim)) {
            return true
        }

        var *k = e->args[0]
        if is_null_addr(k) || k->is_dependent() || k->is_instantiation_dependent() {
            return true
        }

        var *x? = self._canon(k)
        if x == &null || !isa<RecordType>(x) {
            return true
        }

        var *xd? = cast<RecordType>(x)->decl
        if xd == &null || decl_is_imported(NameLookup::representative(xd)) {
            return true
        }

        var *hd? = self.sc->well_known->get(WellKnownType::Hash)
        if hd == &null {
            return true
        }

        var empty: [*Type]
        var *iface? = self.sc->types->record(
            NameLookup::representative(hd),
            unsafe &empty,
        )

        var *row? = self.conforms(x, iface)
        if row != &null && row->ok {
            return true
        }

        self._report(at, &null, x, iface, row, chain)
        return false
    }

    /// The rows of the `impl` bounds of the extension `prim` is a member
    /// of (`extend <K impl I> Box<K>`, `extend <K> Box<K> requires K impl
    /// I`) at instance `e`, appended to `rows`, as _bound_rows does for
    /// the member's own: a conformance the compiler provides (Copyable on
    /// a COPY type, Hash on a pointer) has its witness emitted only where
    /// an instance carries its row. A bound not met is reported at `at`;
    /// false then.
    priv fn _extension_rows(self,
                            e:     *InstanceEntry,
                            prim:  *Decl,
                            at:    SourceRange,
                            chain: *InstanceEntry?,
                            rows:  *[*ConformanceRow]) -> bool {
        var *xd? = decl_extension_of(prim)
        if xd == &null {
            return true
        }

        var ok                        = true
        var xdd:    *Decl             = xd
        var bounds: [*ConstraintExpr]
        self._impl_bounds(decl_requires_clause(xdd), &bounds)
        for var i: usize = 0; i < bounds.size(); ++i {
            var *b   = bounds[i]
            var *gp? = self._param_named(b, xdd)
            if gp != &null && gp->is_pack {
                continue
            }

            // `requires S::Item impl I`: the associated type at e's
            // arguments, whose row the instance needs as much as a
            // parameter's (a primitive's Copyable witness is emitted only
            // where a row names it).
            var *x? = if (gp != &null) => (self._arg_of(e, prim, gp))
                      else => self._assoc_bound_arg(b, xdd, e)
            var *iface? = self._bound_iface(b, xdd, e)
            if x == &null || iface == &null || x->is_dependent() || iface->is_dependent() {
                continue
            }

            if !self._take_bound_row(x, iface, b, at, chain, rows) {
                ok = false
            }
        }

        return ok
    }

    /// The row of bound `b` (`x impl iface`) appended to `rows`; a bound
    /// `x` does not meet is reported at `at`, false then.
    priv fn _take_bound_row(self,
                            x:     *Type,
                            iface: *Type,
                            b:     *ConstraintExpr,
                            at:    SourceRange,
                            chain: *InstanceEntry?,
                            rows:  *[*ConformanceRow]) -> bool {
        var *row? = self.conforms(x, iface)
        if row == &null || !row->ok {
            self._report(at, b, x, iface, row, chain)
            return false
        }

        return self._push_closure(row, x, &*rows, at, b)
    }

    /// The rows of the `impl` bounds of the partial specialization record
    /// instance `e` takes its body from, appended to `rows` as _bound_rows
    /// does for the primary's: the partial's body reaches members through
    /// those bounds' witnesses, and a witness is emitted only where an
    /// instance carries its row. The partial was selected because they
    /// hold; one this file cannot use is reported at `at`, false then.
    priv fn _partial_rows(self,
                          e:     *InstanceEntry,
                          prim:  *Decl,
                          at:    SourceRange,
                          chain: *InstanceEntry?,
                          rows:  *[*ConformanceRow]) -> bool {
        if isa<Declarations::FunctionDecl>(prim) || e->decl == &null {
            return true
        }

        var pargs: [*Type?]
        var *part? = NameLookup::representative(
            self.sc->selected_partial(e->decl, &pargs),
        )

        if part == &null {
            return true
        }

        var bounds: [*ConstraintExpr]
        self._impl_bounds(decl_requires_clause(part), &bounds)
        if bounds.size() == 0 {
            return true
        }

        var ok = true
        var d  = Deduction(self.sc, &null)
        d.bind_partial(part, pargs)
        for var i: usize = 0; i < bounds.size(); ++i {
            var *b      = bounds[i]
            var *x?     = self._constraint_arg(b, &d)
            var *iface? = self._subst(b->rhs, &d)
            if x == &null || iface == &null || self._iface_decl(iface) == &null {
                continue
            }

            if !self._take_bound_row(x, iface, b, at, chain, rows) {
                ok = false
            }
        }

        return ok
    }

    /// The value arguments of instance `e` in the range of `prim`'s
    /// parameters. What is written is checked where it stands (GenericArgs);
    /// `Small<N>` in a generic body has its value here only.
    priv fn _value_args_ok(self,
                           e:     *InstanceEntry,
                           prim:  *Decl,
                           at:    SourceRange,
                           chain: *InstanceEntry?) -> bool {
        if decl_is_imported(prim) {
            return true
        }

        var gps = decl_generic_params(prim)
        for var i: usize = 0; i < gps.size() && i < e->args.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack {
                return true
            }

            if !gp->is_const_param || gp->value_type == &null {
                continue
            }

            var *want? = canon_unqual(unwrap!(gp->value_type)->canonical)
            var read   = want != &null && want->is_dependent()
            if read {
                var d = Deduction(self.sc, &null)
                d.bind_instance_args(prim, e->args, false)
                want = d.substitute(want)
            }

            var slot = ValueSlot(self.sc)
            if slot.holds(e->args[i], want, read) {
                continue
            }

            var nm = self.sc->ctx->get_spelling(gp->name)
            var b = self.sc->diag->report(
                slot.diag(),
                at.start,
                GenericArgs::misfit(nm, self.tu.str(want), slot.why),
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::R060N),
                gp->range.start,
                f"'{nm}' is declared here",
            )->child_first(gp->range)

            slot.explain(&b)
            if chain != &null {
                self.chain_notes(&b, chain)
            }

            b.emit()
            return false
        }

        return true
    }

    /// The value predicates of `prim`'s `requires` (every conjunct that is
    /// not a top-level `T impl I` / `T derives B`, which the rows above
    /// check) at instance `e`: one known false is SC300E at `at`, naming
    /// the conjunct and why. A predicate the evaluator cannot decide (a
    /// struct's `sizeof`, an `eval fn`) is left to the emitted C++. A value
    /// parameter or an `eval` constant is read at the instance's arguments.
    /// Where none is false, `rows` gets those of their tests (_pred_rows)
    priv fn _value_preds_ok(self,
                            e:     *InstanceEntry,
                            prim:  *Decl,
                            at:    SourceRange,
                            chain: *InstanceEntry?,
                            rows:  *[*ConformanceRow]) -> bool {
        // an extension member's predicates are its block's too
        var *x?          = decl_extension_of(prim)
        var vps: [*Expr]
        if x != &null {
            self._value_preds(decl_requires_clause(x), &vps)
        }

        self._value_preds(decl_requires_clause(prim), &vps)
        if vps.size() == 0 {
            return true
        }

        var d = Deduction(self.sc, &null)
        d.bind_instance_args(prim, e->args, false)
        for var i: usize = 0; i < vps.size(); ++i {
            if !self._pred_false(vps[i], &d, 0, self._values_decidable(vps[i])).known {
                continue
            }

            if e == self._quiet_for {
                return false
            }

            var args = self._bindings_text(prim, &d)
            if args.size() == 0 && x != &null {
                args = self._bindings_text(x, &d)
            }

            var b = self.sc->diag->report(
                DiagID::SC300E,
                at.start,
                f"'{self.inst_name(e)}' cannot be used: its 'requires' clause does not hold",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC300N),
                vps[i]->range.start,
                self._why_false(vps[i], &d, 0, args),
            )->child_first(vps[i]->range)

            if chain != &null {
                self.chain_notes(&b, chain)
            }

            b.emit()
            return false
        }

        self._pred_rows(&vps, &d, rows)
        return true
    }

    /// The rows of the conformances that make the value predicates `vps`
    /// hold under `d`, appended to `rows`. A `T impl I` under `||` is the
    /// interface's concept in C++, as a body's test is (_ask_tests): false
    /// where no instance carries its row. A refused row stays out, since a
    /// clause leaves a hidden member undecided (_constraint_vp_at)
    priv fn _pred_rows(self, vps: *[*Expr], d: *Deduction, rows: *[*ConformanceRow]) {
        var tests: [*ConstraintExpr]
        for var i: usize = 0; i < vps->size(); ++i {
            self._settling_tests(
                (*vps)[i],
                d,
                self._values_decidable((*vps)[i]),
                &tests,
            )
        }

        var asked: [*ConformanceRow]
        for var i: usize = 0; i < tests.size(); ++i {
            self._constraint_vp_at(tests[i], d, 0, &asked)
        }

        for var i: usize = 0; i < asked.size(); ++i {
            var seen: [*ConformanceRow]
            if asked[i]->ok && !(asked[i] in *rows) && self._testable(asked[i], &seen) {
                rows->push(asked[i])
            }
        }
    }

    /// Whether an instance may carry `row` for a test alone: its witness, and
    /// that of each row it rests on, builds. A fixed array's names its
    /// element's, which a clause does not ask for. A structural one whose
    /// member may panic with more than its requirement allows is an error
    /// where an instance carries it (PanicEffectChecking::hold_row). `seen`
    /// holds the rows already walked: an associated type can lead back
    priv fn _testable(self, row: *ConformanceRow, @inout seen: [*ConformanceRow]) -> bool {
        if row in seen {
            return true
        }

        seen.push(row)
        if isa_and_present<FixedArrayType>(row->conformer) {
            return false
        }

        if row->declared == &null {
            for var i: usize = 0; i < row->witnesses.size(); ++i {
                var beyond: [*Type]
                if panic_beyond(&self.tu, row, i, &beyond) != PanicKnown::No {
                    return false
                }
            }
        }

        for var i: usize = 0; i < row->bound_rows.size(); ++i {
            if !self._testable(*row->bound_rows.get(i), &seen) {
                return false
            }
        }

        for var i: usize = 0; i < row->assoc_rows.size(); ++i {
            if !self._testable(*row->assoc_rows.get(i), &seen) {
                return false
            }
        }

        return true
    }

    /// The `impl` tests that settle predicate `e0` under `d`, appended to
    /// `out`. Where one operand settles a `||` or a `&&`, the tests of the
    /// other are left out: a row makes its witness part of the program, and
    /// the clause asks nothing of that one. An operand with no test is taken
    /// before one with some
    priv fn _settling_tests(self,
                            e0:         *Expr?,
                            d:          *Deduction,
                            values:     bool,
                            @inout out: [*ConstraintExpr]) {
        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return
        }

        if isa<UnaryOperatorExpr>(e) {
            self._settling_tests(
                cast<UnaryOperatorExpr>(e)->operand,
                d,
                values,
                &out,
            )

            return
        }

        if !isa<BinaryOperatorExpr>(e) {
            var uses = _NestedUses()
            uses.tests_only = true
            uses.dispatch_expr(e)
            for var i: usize = 0; i < uses.tests.size(); ++i {
                out.push(uses.tests[i])
            }

            return
        }

        var *b                   = cast<BinaryOperatorExpr>(e)
        var k                    = b->op_token.kind
        var l: [*ConstraintExpr]
        var r: [*ConstraintExpr]
        self._settling_tests(b->lhs, d, values, &l)
        self._settling_tests(b->rhs, d, values, &r)
        var any = k == TokenKind::OpPipePipe || k == TokenKind::KwOr
        if any || k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
            // which side settles it, not whether the clause holds: what that
            // rests on is noted where the clause is read
            var *q = &self.sc->open_rows
            var m  = q->mark()
            var lv = self._vp(b->lhs, d, 0, values)
            var rv = self._vp(b->rhs, d, 0, values)
            q->forget(m)
            var settles = rv.known && (rv.v != 0) == any
            if lv.known && (lv.v != 0) == any && (!settles || l.size() == 0 || r.size() > 0) {
                r.clear()
            } else if settles {
                l.clear()
            }
        }

        for var i: usize = 0; i < l.size(); ++i {
            out.push(l[i])
        }

        for var i: usize = 0; i < r.size(); ++i {
            out.push(r[i])
        }
    }

    /// # a whole `requires` clause under a deduction

    /// The first conjunct of `f`'s `requires` known false under `d`, top-
    /// level conformances included, and why; `known` false when every
    /// conjunct holds or cannot be decided. OverloadResolution asks it of
    /// each viable generic candidate: a known-false clause makes the
    /// candidate not viable.
    pub fn clause_false(self, f: *Declarations::FunctionDecl?, d: *Deduction) -> ClauseFalse {
        if f == &null {
            return ClauseFalse{}
        }

        return self._first_false(f, self.clause_of(f), d)
    }

    /// clause_false for the clause of the extension `f` is a member of
    /// (`extend <T impl I> Box<T>`, `extend <T> Box<T> requires ...`): its
    /// bounds are the candidate's as well, on the receiver's arguments.
    pub fn extension_clause_false(self,
                                  f: *Declarations::FunctionDecl?,
                                  d: *Deduction) -> ClauseFalse {
        var *x? = self._ext_clause_of(f)
        if x == &null {
            return ClauseFalse{}
        }

        return self._first_false(f, x, d)
    }

    /// The clause of the extension `f` is a member of, or null: no
    /// extension, or one with no bound.
    priv fn _ext_clause_of(self, f: *Declarations::FunctionDecl?) -> *Expr? {
        if f == &null {
            return &null
        }

        var *ext? = decl_extension_of(f)
        if ext == &null {
            return &null
        }

        return decl_requires_clause(ext)
    }

    /// The first conjunct of `req` known false under `d` (clause_false).
    priv fn _first_false(self,
                         f:   *Declarations::FunctionDecl?,
                         req: *Expr?,
                         d:   *Deduction) -> ClauseFalse {
        var out         = ClauseFalse{}
        var cs: [*Expr]
        conjuncts(req, &cs)
        var *q = &self.sc->open_rows
        var m  = q->mark()
        for var i: usize = 0; i < cs.size(); ++i {
            var *c = cs[i]
            var no = false
            if isa<ConstraintExpr>(c) {
                var v = self._constraint_vp(cast<ConstraintExpr>(c), d)
                no = v.known && v.v == 0
            } else {
                no = self._pred_false(c, d, 0, self._values_decidable(c)).known
            }

            if no {
                q->forget(m)
                out.known = true
                out.part  = c
                // A member whose clause names its type's parameter alone.
                var bt = self._bindings_text(f, d)
                if bt.size() == 0 && f != &null {
                    var *dc? = unwrap!(f)->semantic_dc
                    if dc != &null {
                        bt = self._bindings_text(unwrap!(dc)->owner_decl(), d)
                    }
                }

                out.why = self._why_false(c, d, 0, bt)

                return out
            }
        }

        q->keep(m)
        return out
    }

    /// # constraint ordering

    /// [temp.constr.order]: whether `a`'s associated constraints are more
    /// constrained than `b`'s, for two generic candidates whose template
    /// heads and parameter lists are otherwise equivalent (OverloadResolution
    /// asks it to break a tie partial ordering leaves). `a` is at least as
    /// constrained as `b` when `b` has no constraint, or when both have
    /// and a's subsumes b's; more constrained when that holds one way only.
    /// Inline bounds are clause conjuncts, so `<T impl I>` counts as
    /// `requires T impl I`.
    pub fn more_constrained(self,
                            a: *Declarations::FunctionDecl?,
                            b: *Declarations::FunctionDecl?) -> bool {
        var atoms: [ClauseAtom]
        var *ra?                = self.clause_of(a)
        var *rb?                = self.clause_of(b)
        var *xa?                = self._ext_clause_of(a)
        var *xb?                = self._ext_clause_of(b)
        if !self._in_cxx_head(ra, a, 0)
            || !self._in_cxx_head(rb, b, 0)
            || !self._in_cxx_head(xa, &null, 0)
            || !self._in_cxx_head(xb, &null, 0) {
            return false
        }

        return self._at_least_as_constrained(a, ra, xa, b, rb, xb, &atoms)
            && !self._at_least_as_constrained(b, rb, xb, a, ra, xa, &atoms)
    }

    /// Clause `e` is made only of what the emitted C++ template head
    /// carries (Speller::requires_clause, Speller::fn_preds_in_head):
    /// conformances to a concrete interface, which are concepts there, and
    /// value predicates over literals, value parameters, `sizeof` and
    /// `alignof`, under `!` `-` `~`, builtin arithmetic, comparisons, `&&`
    /// and `||`, and `P derives B` over a type parameter of `f` itself,
    /// which the head spells as one concept (Speller::derives_text). `f` is
    /// null for an extension's clause, whose `derives` bounds stay off its
    /// members' heads. A call or a trait test this does not know to spell
    /// is not in the head, so two overloads told apart only by one are one
    /// C++ template: ordering them in Kairo would accept what clang
    /// rejects, and they stay ambiguous. Null holds.
    priv fn _in_cxx_head(self, e0: *Expr?, f: *Declarations::FunctionDecl?, depth: u32) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return true
        }

        if depth > 64 {
            return false
        }

        if isa<IntegerLiteralExpr>(e)
            || isa<BooleanLiteralExpr>(e)
            || isa<SizeOfExpr>(e)
            || isa<AlignOfExpr>(e) {
            return true
        }

        var *ce? = dyn_cast<ConstraintExpr>(e)
        if ce != &null {
            if is_null_addr(ce->rhs) || ce->rhs->canonical == &null {
                return false
            }

            if ce->is_derives() {
                var *gp? = self._own_bound_param(ce)
                return f != &null
                    && gp != &null
                    && NameLookup::representative(gp->owner) == NameLookup::representative(
                        f,
                    )
            }

            return self._iface_decl(canon_unqual(ce->rhs->canonical)) != &null
        }

        var *id? = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            return gp != &null && gp->is_const_param
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            var k = u->op_token.kind
            if u->resolved_op != &null
                || !(k == TokenKind::OpExclaim
                    || k == TokenKind::KwNot
                    || k == TokenKind::OpMinus
                    || k == TokenKind::OpTilde) {
                return false
            }

            return self._in_cxx_head(u->operand, f, depth + 1)
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            if b->resolved_op != &null || !ConformanceChecking::_head_binary_op(b->op_token.kind) {
                return false
            }

            return self._in_cxx_head(b->lhs, f, depth + 1)
                && self._in_cxx_head(b->rhs, f, depth + 1)
        }

        return false
    }

    /// The binary operators a predicate in a C++ head is spelled with
    /// (Speller::_pred_op).
    priv static fn _head_binary_op(k: TokenKind) -> bool {
        return k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
            || k == TokenKind::OpPercent
            || k == TokenKind::OpLess
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreater
            || k == TokenKind::OpGreaterEqual
            || k == TokenKind::OpEqualEqual
            || k == TokenKind::OpExclaimEqual
            || k == TokenKind::OpAmpAmp
            || k == TokenKind::KwAnd
            || k == TokenKind::OpPipePipe
            || k == TokenKind::KwOr
            || k == TokenKind::OpAmp
            || k == TokenKind::KwBitand
            || k == TokenKind::OpPipe
            || k == TokenKind::KwBitor
            || k == TokenKind::OpCaret
            || k == TokenKind::KwXor
            || k == TokenKind::OpLessLess
            || k == TokenKind::OpGreaterGreater
    }

    /// `f`'s `requires` clause, its bounds included; null when it has none.
    pub fn clause_of(self, f: *Declarations::FunctionDecl?) -> *Expr? {
        if f == &null {
            return &null
        }

        if f->requires_clause != &null {
            return f->requires_clause
        }

        return decl_requires_clause(NameLookup::representative(f))
    }

    /// P subsumes Q ([temp.constr.order]/1) when every clause of P's
    /// disjunctive normal form shares an atom with every clause of Q's
    /// conjunctive normal form. A normal form past CLAUSE_NORMAL_MAX clauses
    /// subsumes nothing, so an ordering never rests on a truncated form.
    /// A candidate's constraints are its own clause (`ra`, `rb`) and its
    /// extension's (`xa`, `xb`), which its C++ head carries as one.
    priv fn _at_least_as_constrained(self,
                                     a:     *Declarations::FunctionDecl?,
                                     ra:    *Expr?,
                                     xa:    *Expr?,
                                     b:     *Declarations::FunctionDecl?,
                                     rb:    *Expr?,
                                     xb:    *Expr?,
                                     atoms: *[ClauseAtom]) -> bool {
        if rb == &null && xb == &null {
            return true
        }

        if ra == &null && xa == &null {
            return false
        }

        var p: [[u32]]
        var q: [[u32]]
        if !self._normal_form_of(a, ra, xa, true, &p, atoms)
            || !self._normal_form_of(b, rb, xb, false, &q, atoms) {
            return false
        }

        for var i: usize = 0; i < p.size(); ++i {
            for var j: usize = 0; j < q.size(); ++j {
                var shared = false
                for var x: usize = 0; x < p[i].size() && !shared; ++x {
                    for var y: usize = 0; y < q[j].size(); ++y {
                        if p[i][x] == q[j][y] {
                            shared = true
                            break
                        }
                    }
                }

                if !shared {
                    return false
                }
            }
        }

        return true
    }

    /// `e` as clauses of atom ids (into `atoms`): disjunctive normal
    /// form when `dnf` (a disjunction of conjunctions), conjunctive
    /// otherwise. Parentheses are transparent ([temp.constr.normal]/1.1);
    /// `&&` and `||` are the only connectives, and anything under `!` is one
    /// atom. False when the form outgrows CLAUSE_NORMAL_MAX.
    priv fn _normal_form(self,
                         f:     *Declarations::FunctionDecl?,
                         e0:    *Expr?,
                         dnf:   bool,
                         out:   *[[u32]],
                         atoms: *[ClauseAtom],
                         depth: u32) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || depth > 64 {
            return false
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            var k      = b->op_token.kind
            var is_and = k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd
            var is_or  = k == TokenKind::OpPipePipe || k == TokenKind::KwOr
            if is_and || is_or {
                var l: [[u32]]
                var r: [[u32]]
                if !self._normal_form(f, b->lhs, dnf, &l, atoms, depth + 1)
                    || !self._normal_form(f, b->rhs, dnf, &r, atoms, depth + 1) {
                    return false
                }

                // A conjunction in disjunctive form (a disjunction in
                // conjunctive form) distributes: every clause of one side
                // joined with every clause of the other.
                if is_and == dnf {
                    for var i: usize = 0; i < l.size(); ++i {
                        for var j: usize = 0; j < r.size(); ++j {
                            var c = l[i].copy()
                            for var x: usize = 0; x < r[j].size(); ++x {
                                c.push(r[j][x])
                            }

                            out->push(c)
                            if out->size() > CLAUSE_NORMAL_MAX {
                                return false
                            }
                        }
                    }

                    return true
                }

                for var i: usize = 0; i < l.size(); ++i {
                    out->push(l[i].copy())
                }

                for var j: usize = 0; j < r.size(); ++j {
                    out->push(r[j].copy())
                }

                return out->size() <= CLAUSE_NORMAL_MAX
            }
        }

        var one: [u32]
        one.push(self._atom_id(f, e, atoms))
        out->push(one)
        return true
    }

    /// The normal form (_normal_form) of the conjunction of `r` and `x`,
    /// either of which may be null.
    priv fn _normal_form_of(self,
                            f:     *Declarations::FunctionDecl?,
                            r:     *Expr?,
                            x:     *Expr?,
                            dnf:   bool,
                            out:   *[[u32]],
                            atoms: *[ClauseAtom]) -> bool {
        if x == &null || r == &null {
            return self._normal_form(
                f,
                if (r != &null) => (r) else => x,
                dnf,
                out,
                atoms,
                0,
            )
        }

        var l: [[u32]]
        var m: [[u32]]
        if !self._normal_form(f, r, dnf, &l, atoms, 0)
            || !self._normal_form(f, x, dnf, &m, atoms, 0) {
            return false
        }

        // A conjunction: in conjunctive form the clauses of both sides; in
        // disjunctive form every clause of one joined with every clause of
        // the other.
        if !dnf {
            for var i: usize = 0; i < l.size(); ++i {
                out->push(l[i].copy())
            }

            for var j: usize = 0; j < m.size(); ++j {
                out->push(m[j].copy())
            }

            return out->size() <= CLAUSE_NORMAL_MAX
        }

        for var i: usize = 0; i < l.size(); ++i {
            for var j: usize = 0; j < m.size(); ++j {
                var c = l[i].copy()
                for var k: usize = 0; k < m[j].size(); ++k {
                    c.push(m[j][k])
                }

                out->push(c)
                if out->size() > CLAUSE_NORMAL_MAX {
                    return false
                }
            }
        }

        return true
    }

    /// The id of atom `e` of `f`'s clause in `atoms`, added when new;
    /// equal ids are identical atoms (ClauseAtom).
    priv fn _atom_id(self, f: *Declarations::FunctionDecl?, e: *Expr, atoms: *[ClauseAtom]) -> u32 {
        var a = ClauseAtom{}
        a.expr = e
        var *ce? = dyn_cast<ConstraintExpr>(e)
        if ce != &null && !is_null_addr(ce->rhs) && ce->rhs->canonical != &null {
            var *rhs? = canon_unqual(ce->rhs->canonical)
            var *gp?  = self._own_bound_param(ce)
            if gp != &null
                && rhs != &null
                && !rhs->is_dependent()
                && (ce->is_derives() || self._iface_decl(rhs) != &null) {
                a.expr       = &null
                a.iface      = rhs
                a.is_derives = ce->is_derives()
                var *ext? = decl_extension_of(f)
                if NameLookup::representative(gp->owner) == NameLookup::representative(
                    f,
                ) {
                    a.param = gp->index
                } else if ext != &null
                    && NameLookup::representative(gp->owner) == NameLookup::representative(
                        ext,
                    ) {
                    // An extension's parameters lead its members' C++ heads,
                    // so two extensions of one record name the same
                    // template parameter by position.
                    a.param = EXT_PARAM_BASE + gp->index
                } else {
                    a.gp = gp
                }
            }
        }

        for var i: usize = 0; i < atoms->size(); ++i {
            var *o = &(*atoms)[i]
            if a.expr != &null || o->expr != &null {
                if a.expr == o->expr {
                    return i as u32
                }

                continue
            }

            if o->iface == a.iface
                && o->is_derives == a.is_derives
                && o->gp == a.gp
                && o->param == a.param {
                return i as u32
            }
        }

        atoms->push(a)
        return (atoms->size() - 1) as u32
    }

    /// The type parameter conjunct `ce` bounds (`T` of `T impl I`, `T
    /// derives B`), or null for a pack, an associated type or anything
    /// else the C++ head does not spell as a concept over a parameter.
    priv fn _own_bound_param(self, ce: *ConstraintExpr) -> *Declarations::GenericParamDecl? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(ce->lhs),
        )

        var *gp? = if (id != &null) => (dyn_cast_if_present<Declarations::GenericParamDecl>(
                       id->resolved_decl,
                   ))
                   else => &null
        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        return gp
    }

    /// `P impl I` / `P derives B` under `d`: known when P's argument and the
    /// bound are concrete. A conformance is decided by the same table the
    /// bounds are (conforms), a `derives` by the argument's bases.
    priv fn _constraint_vp(self, c: *ConstraintExpr, d: *Deduction) -> PartialPredValue {
        return self._constraint_vp_at(c, d, 0)
    }

    /// `rows`, when given, takes the row of a conformance that holds, or of
    /// one refused (ConformanceRow::refused).
    priv fn _constraint_vp_at(self,
                              c:     *ConstraintExpr,
                              d:     *Deduction,
                              depth: u32,
                              rows:  *[*ConformanceRow]? = null) -> PartialPredValue {
        var out = PartialPredValue{}
        var *x? = self._constraint_arg(c, d)
        if is_null_addr(c->rhs) {
            return out
        }

        if x == &null {
            out.known = self._open_bound_holds(c, d) || self._open_record_conforms(c, d, depth)
            out.v = 1
            return out
        }

        var *rhs? = self._subst(c->rhs, d)
        if rhs == &null {
            return out
        }

        rhs = canon_unqual(rhs)
        if c->is_derives() {
            if !isa_and_present<RecordType>(rhs) {
                return out
            }

            out.known = true
            out.v = if (Substitution(self.sc).derives_from(x, rhs)) => (1) else => 0
            return out
        }

        if self._iface_decl(rhs) == &null {
            return out
        }

        // A row that fails only because its witness is hidden from this file
        // (a `priv` member, an extension not imported) is one the emitted
        // C++ concept, which sees every member, calls met: undecided, so
        // Kairo never selects an overload C++ would not. A call this leaves
        // tied is reported as the hidden member (report_hidden_tie). A test
        // in a body is decided: its instance carries the refused row, by
        // which the concept gives the same answer.
        var *row? = self.conforms(x, rhs)
        if row == &null {
            // asked for inside its own question: met, and an answer only where
            // it is given (_row_given)
            out.known = self.sc->open_rows.given != usize::MAX
            out.v     = 1
            return out
        }

        var refused = row->refused
        if refused && rows != &null {
            unwrap!(rows)->push(unwrap!(row))
        }

        if !row->ok && row->hidden != &null && !(refused && self._in_body) {
            return out
        }

        out.known = true
        out.v     = if (row->ok) => (1) else => 0
        if out.v != 0 && rows != &null && !(unwrap!(row) in *unwrap!(rows)) {
            unwrap!(rows)->push(unwrap!(row))
        }

        return out
    }

    /// `P impl I` where `d` binds P to a dependent record (`Both<E>` in a
    /// generic body): it holds when the record's class lists `impl I`, or an
    /// extension of it does whose clause holds over the record's arguments,
    /// an open one through its parameter's bounds (`extend <E impl Elem>
    /// Both<E> impl ExactSize` under `<E impl Elem>`). Only a conformance
    /// that holds is decided: conformance is structural, so an instance may
    /// meet one that no declaration lists. A generic interface is not
    /// decided, since the edges are matched by declaration, not arguments.
    priv fn _open_record_conforms(self, c: *ConstraintExpr, d: *Deduction, depth: u32) -> bool {
        if depth > 8 || c->is_derives() {
            return false
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->lhs),
        )

        var *gp? = if (id != &null) => (dyn_cast_if_present<Declarations::GenericParamDecl>(
                       id->resolved_decl,
                   ))
                   else => &null
        if gp == &null || gp->is_pack || gp->owner == &null {
            return false
        }

        var *b? = d->lookup(gp->owner, gp->index)
        if b == &null {
            b = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        var *x?   = if (b != &null) => (self._canon(b)) else => &null
        var *rhs? = self._subst(c->rhs, d)
        if x == &null || rhs == &null {
            return false
        }

        x   = canon_unqual(x)
        rhs = canon_unqual(rhs)
        var *idecl? = self._iface_decl(rhs)
        var *rd?    = self.tu.record_decl(x)
        if !isa_and_present<RecordType>(x) || !unwrap!(x)->is_dependent() || idecl == &null || rd == &null {
            return false
        }

        if decl_generic_params(idecl).size() != 0 {
            return false
        }

        var sub = Substitution(self.sc)
        if sub.record_declares(x, rhs) {
            return true
        }

        var unsafe *exts = self.ml.extensions_of_decl(
            NameLookup::representative(self.tu.pattern_of(rd)),
        )

        if exts == &null {
            return false
        }

        for var i: usize = 0; i < exts->size(); ++i {
            var *ext = (*exts)[i]
            // An extension of one concrete instance (`extend Box<i32>`)
            // says nothing about `Box<E>`.
            if is_null_addr(ext)
                || ext->target == &null
                || unwrap!(ext->target)->canonical == &null
                || !unwrap!(unwrap!(ext->target)->canonical)->is_dependent()
                || !sub.extension_declares(ext, rhs) {
                continue
            }

            var ed = Deduction(self.sc, &null)
            if ed.unify(canon_unqual(unwrap!(ext->target)->canonical), x, false) == ImplicitRank::None {
                continue
            }

            if self._clause_holds_at(decl_requires_clause(ext), &ed, depth + 1) {
                return true
            }
        }

        return false
    }

    /// Every conjunct of `req` known true under `d`; no clause holds.
    priv fn _clause_holds_at(self, req: *Expr?, d: *Deduction, depth: u32) -> bool {
        var cs: [*Expr]
        conjuncts(req, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *e? = self.tu.strip_parens(cs[i])
            var v = if (isa_and_present<ConstraintExpr>(e)) => (self._constraint_vp_at(
                        cast<ConstraintExpr>(unwrap!(e)),
                        d,
                        depth,
                    ))
                    else => self._vp(e, d, 0)
            if !v.known || v.v == 0 {
                return false
            }
        }

        return true
    }

    /// SC162E for the first conformance in `f`'s clause, under `d`, that
    /// stays undecided only because its witness is hidden from this file
    /// (a member that is not `pub`, an extension not imported:
    /// _constraint_vp). Overload resolution
    /// reports it in place of "ambiguous" when such a clause is what keeps
    /// two candidates tied: the fix is the member's visibility or the
    /// import, not a cast. False when the clause has no such conformance.
    pub fn report_hidden_tie(self,
                             f:  *Declarations::FunctionDecl?,
                             d:  *Deduction,
                             at: SourceRange) -> bool {
        return self._hidden_tie_in(self.clause_of(f), d, at, 0)
    }

    priv fn _hidden_tie_in(self, e0: *Expr?, d: *Deduction, at: SourceRange, depth: u32) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || depth > 16 {
            return false
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            return self._hidden_tie_in(u->operand, d, at, depth + 1)
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            return self._hidden_tie_in(b->lhs, d, at, depth + 1)
                || self._hidden_tie_in(b->rhs, d, at, depth + 1)
        }

        var *ce? = dyn_cast<ConstraintExpr>(e)
        if ce == &null || ce->is_derives() || is_null_addr(ce->rhs) {
            return false
        }

        var *x? = self._constraint_arg(ce, d)
        var *r? = self._subst(ce->rhs, d)
        if x == &null || r == &null {
            return false
        }

        r = canon_unqual(r)
        if self._iface_decl(r) == &null {
            return false
        }

        var *row? = self.conforms(x, r)
        if row == &null || row->ok || row->hidden == &null {
            return false
        }

        var *hr? = row->hidden
        var *hf? = dyn_cast_if_present<Declarations::FunctionDecl>(hr)
        var hn = if (hf != &null) => (self._req_name(hf)) else => self.tu.decl_name(hr)
        var xs  = self.tu.str(x)
        var is  = self.tu.str(r)
        var vis = self._sees(hr)
        var msg = if (vis) => (f"cannot choose an overload here: '{xs}' has a '{hn}' that would implement '{is}', but it is not public")
                  else => f"cannot choose an overload here: '{xs}' implements '{is}' only through '{hn}', in an extension this file does not import"
        var db = self.sc->diag->report(DiagID::SC162E, at.start, msg.copy())
        db.first(at)
        db.note(ce->range.start, "the overloads are told apart by this test")->child_first(
            ce->range,
        )

        var hat = if (hf != &null
                      && hf->is_operator
                      && hf->op_token.size() > 0) => (hf->op_token[0].range)
                  else => decl_name_tok(hr).range
        if vis {
            db.note(
                hat.start,
                f"'{hn}' is declared here: a member that is not public implements an interface only for an 'impl' declared in its own file",
            )->child_first(hat)
            var written = unwrap!(hr)->visibility_range()
            if written.is_valid() {
                db.fix(written, "pub", f"make '{hn}' public")
            } else {
                db.insert(unwrap!(hr)->range.start, "pub ", f"make '{hn}' public")
            }
        } else {
            db.note(
                hat.start,
                f"'{hn}' is declared here: import the file that declares this extension",
            )->child_first(hat)
        }

        db.emit()
        return true
    }

    /// The parameter of an enclosing generic that `d` binds the parameter
    /// conjunct `c` constrains to (an open type: the call is in a generic
    /// body and its argument has that parameter's type), or null.
    priv fn _open_param(self, c: *ConstraintExpr, d: *Deduction) -> *GenericParamType? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->lhs),
        )

        if id == &null {
            return &null
        }

        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        var *x? = d->lookup(gp->owner, gp->index)
        if x == &null {
            x = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        if x == &null {
            return &null
        }

        var *cx? = self._canon(x)
        if cx == &null {
            return &null
        }

        var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(cx))
        if g == &null || g->is_pack || g->owner == &null {
            return &null
        }

        return g
    }

    /// `P impl I` / `P derives B` where `d` binds P to an open parameter
    /// (_open_param): it holds when that parameter's declared bounds grant
    /// it, a bound that is `I` (or an interface deriving a non-generic `I`),
    /// or a base that is or derives `B`. A generic body is checked against
    /// its bounds (generics.mdx), so this is what the body may rely on;
    /// false means only that no bound promises it, since an instance may
    /// still meet it.
    priv fn _open_bound_holds(self, c: *ConstraintExpr, d: *Deduction) -> bool {
        var *g? = self._open_param(c, d)
        if g == &null {
            return false
        }

        var *rhs? = self._subst(c->rhs, d)
        if rhs == &null {
            return false
        }

        rhs = canon_unqual(rhs)
        var it = self.sc->bounds.find((if (g->owner != null) => (unwrap!(g->owner) as usize) else => (0 as usize)) as u64)
        if it == self.sc->bounds.end() {
            var rep: *Decl? = NameLookup::representative(g->owner)
            it = self.sc->bounds.find((if (rep != null) => (unwrap!(rep) as usize) else => (0 as usize)) as u64)
        }

        if it == self.sc->bounds.end() {
            return self._clause_grants(g, c, rhs)
        }

        var *_set = &it->second
        var list = if (c->is_derives()) => (&_set->derives_constraints)
                   else => &_set->impl_constraints
        for var i: usize = 0; i < list->size(); ++i {
            var *b = (*list)[i]
            var *id? = if (!is_null_addr(b)) => (dyn_cast_if_present<NamedIdentExpr>(
                           self.tu.strip_parens(b->lhs),
                       ))
                       else => &null
            if id == &null || is_null_addr(b->rhs) || b->rhs->canonical == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            if gp == &null || gp->index != g->param_index || gp->owner == &null {
                continue
            }

            if NameLookup::representative(gp->owner) != NameLookup::representative(
                g->owner,
            ) {
                continue
            }

            var *have? = canon_unqual(b->rhs->canonical)
            if have == rhs {
                return true
            }

            if c->is_derives() {
                if Substitution(self.sc).derives_from(have, rhs) {
                    return true
                }

                continue
            }

            if self._iface_grants(have, rhs) {
                return true
            }
        }

        return self._clause_grants(g, c, rhs)
    }

    /// Whether interface bound `have` grants `rhs`: it is `rhs`, or
    /// derives a non-generic `rhs`.
    priv fn _iface_grants(self, have: *Type?, rhs: *Type?) -> bool {
        if have == rhs {
            return true
        }

        var *want? = self._iface_decl(rhs)
        return want != &null
            && want->generic_params.size() == 0
            && self._iface_decl_derives(self._iface_decl(have), want, 0)
    }

    /// _open_bound_holds through the clauses in force for the body being
    /// checked (TypeUtil::body_clauses): a member's `requires T impl I`
    /// lets it call what needs `T impl I`.
    priv fn _clause_grants(self, g: *GenericParamType, c: *ConstraintExpr, rhs: *Type?) -> bool {
        if c->is_derives() {
            return false
        }

        var cis: [*Type]
        self.tu.append_clause_ifaces(g, &cis)
        for var i: usize = 0; i < cis.size(); ++i {
            if self._iface_grants(cis[i], rhs) {
                return true
            }
        }

        return false
    }

    /// The top-level conjuncts of `f`'s clause that `d` leaves undecided
    /// because they test an open parameter (_open_param): what a call in a
    /// generic body cannot choose a candidate by. A conformance the
    /// parameter's bounds grant is decided.
    pub fn open_conjuncts(self, f: *Declarations::FunctionDecl?, d: *Deduction, out: *[*Expr]) {
        var cs: [*Expr]
        conjuncts(self.clause_of(f), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var v = self.conjunct_vp(cs[i], d)
            if !v.known && self._tests_open(f, cs[i], d, 0) {
                out->push(cs[i])
            }
        }
    }

    /// The first top-level conjunct of clause `req` under `d` that a
    /// generic body's bounds cannot grant, other than a single conformance
    /// (CallTyping reports that one by its bound, with a fix-it): a
    /// disjunction or a parenthesized test (`T impl A || T impl B`) every
    /// operand of which tests an open parameter its bounds do not grant
    /// (_open_bound_holds) or is known false. A generic body is checked
    /// against its bounds (generics.mdx), so such a clause is an error at
    /// the definition, as a single bound is. A negation, a `derives` test
    /// and a value predicate are left to each instance: no bound can
    /// promise them. `open` receives the first open parameter the conjunct
    /// tests; null when no conjunct qualifies.
    pub fn ungranted_conjunct(self,
                              req:  *Expr,
                              d:    *Deduction,
                              open: *(*GenericParamType?)) -> *Expr? {
        var cs: [*Expr]
        conjuncts(req, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if is_null_addr(cs[i]) || isa<ConstraintExpr>(cs[i]) {
                continue
            }

            var g: *GenericParamType? = null
            if self._ungranted(cs[i], d, &g, 0) && g != &null {
                *open = g
                return cs[i]
            }
        }

        return &null
    }

    /// `e` is not granted by the bounds in force (ungranted_conjunct): a
    /// conformance of an open, bounds-checked parameter with no `derives`
    /// bound that no bound grants, a
    /// test known false, a disjunction of such, or a conjunction with one
    /// such operand. `open` receives the first open parameter met.
    priv fn _ungranted(self,
                       e0:    *Expr,
                       d:     *Deduction,
                       open:  *(*GenericParamType?),
                       depth: u32) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || depth > 16 {
            return false
        }

        var *c? = dyn_cast<ConstraintExpr>(e)
        if c != &null {
            if c->is_derives() {
                return false
            }

            var *g? = self._open_param(c, d)
            if g == &null {
                var v = self._constraint_vp(c, d)
                return v.known && v.v == 0
            }

            // A `derives`-bounded parameter is taken on trust, as
            // CallTyping::_param_meets takes it for a single bound.
            var *gt? = g
            if self.tu.op_checked_param(gt) == &null || self.tu.bound_bases(gt).size() > 0 {
                return false
            }

            if self._open_bound_holds(c, d) {
                return false
            }

            if *open == &null {
                *open = g
            }

            return true
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b == &null {
            return false
        }

        var k = b->op_token.kind
        if k == TokenKind::OpPipePipe || k == TokenKind::KwOr {
            return self._ungranted(b->lhs, d, open, depth + 1)
                && self._ungranted(b->rhs, d, open, depth + 1)
        }

        if k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
            return self._ungranted(b->lhs, d, open, depth + 1)
                || self._ungranted(b->rhs, d, open, depth + 1)
        }

        return false
    }

    /// Every top-level conjunct of `f`'s clause is known true under `d`
    /// (no clause holds). OverloadResolution orders candidates by their
    /// constraints only then: one it cannot decide here (an open parameter,
    /// the `sizeof` of a class) may be false where C++ decides it, and C++
    /// would then call the other candidate.
    pub fn clause_decided_true(self, f: *Declarations::FunctionDecl?, d: *Deduction) -> bool {
        var cs: [*Expr]
        conjuncts(self.clause_of(f), &cs)
        conjuncts(self._ext_clause_of(f), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var v = self.conjunct_vp(cs[i], d)
            if !v.known || v.v == 0 {
                return false
            }
        }

        return true
    }

    /// `d` binds one of `f`'s generic parameters to a dependent type: the
    /// call is in a generic body and an argument's type is open there.
    priv fn _binds_open(self, f: *Declarations::FunctionDecl, d: *Deduction) -> bool {
        var fd: *Decl = f
        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var *x? = d->lookup(fd, i as u32)
            if x == &null {
                x = d->lookup(NameLookup::representative(fd), i as u32)
            }

            var *cx? = if (x != &null) => (self._canon(x)) else => &null
            if cx != &null && (cx->is_dependent() || cx->is_instantiation_dependent()) {
                return true
            }
        }

        return false
    }

    /// Whether code under `g` cannot run where `d` binds the generics: 1 it
    /// cannot, 0 it may, -1 only an instance can tell. Only a fact
    /// conjunct_vp knows decides (a type fact such as `sizeof T == 0`, a
    /// literal, and with `values` a value parameter); a run-time condition
    /// never rules code out.
    pub fn guard_rules_out(self, g: *SiteGuard, d: *Deduction, values: bool = false) -> i32 {
        if g->cond == &null {
            return 0
        }

        var saved = self._in_body
        self._in_body = true
        var v = self.conjunct_vp(unwrap!(g->cond), d, values)
        self._in_body = saved
        if !v.known {
            return -1
        }

        var holds = v.v != 0
        if g->kind == GuardKind::WhenTrue {
            return if (holds) => (0) else => 1
        }

        if g->kind == GuardKind::WhenFalse {
            return if (holds) => (1) else => 0
        }

        var *c? = dyn_cast_if_present<Statements::ConditionalStmt>(g->stmt)
        if c == &null {
            return 0
        }

        var ft = FallThrough(self.sc, false)
        if holds {
            return if (ft.block_falls_through(c->then_)) => (0) else => 1
        }

        return if (c->else_ != &null && !ft.falls_through(c->else_)) => (1) else => 0
    }

    /// Whether the instance `d` binds leaves out `site`, a node of its
    /// generic's body, by the conditions filed for it
    /// (InstantiationRegistry::site_guards), answered as guard_rules_out. An
    /// instance has only the `eval if` branches it takes (eval.mdx), so
    /// every check that judges a site per instance asks here first.
    pub fn site_ruled_out(self, site: u64, d: *Deduction) -> i32 {
        var guards: [SiteGuard]
        self.sc->instances->site_guards(site, &guards)
        var out = 0
        for var i: usize = 0; i < guards.size(); ++i {
            var r = self.guard_rules_out(&guards[i], d, true)
            if r == 1 {
                return 1
            }

            if r < 0 {
                out = -1
            }
        }

        return out
    }

    /// The branches of `body`'s `eval if`s the instance `d` binds does not
    /// take, by address, for a check that walks the body. Both branches
    /// where this cannot tell: C++ refuses the one taken.
    pub fn untaken_branches(self, body: *Decl?, d: *Deduction, out: *llvm::DenseSet<u64>) {
        if body == &null {
            return
        }

        var scan = _EvalIfScan()
        scan.dispatch_decl(unwrap!(body))
        for var i: usize = 0; i < scan.ifs.size(); ++i {
            var *n = scan.ifs[i]
            var g  = SiteGuard()
            g.cond = n->cond
            if self.guard_rules_out(&g, d, true) != 0 {
                out->insert(n->then_ as usize as u64)
            }

            g.kind = GuardKind::WhenFalse
            if n->else_ != &null && self.guard_rules_out(&g, d, true) != 0 {
                out->insert(unwrap!(n->else_) as usize as u64)
            }
        }
    }

    /// Conjunct `c` under `d`. Also how a SiteGuard is decided.
    pub fn conjunct_vp(self, c: *Expr, d: *Deduction, values: bool = false) -> PartialPredValue {
        var *e? = self.tu.strip_parens(c)
        if isa_and_present<ConstraintExpr>(e) {
            return self._constraint_vp(cast<ConstraintExpr>(unwrap!(e)), d)
        }

        return self._vp(e, d, 0, values)
    }

    /// `e` tests an open parameter: a conformance or `derives` of one,
    /// under any connective, or any other predicate of a candidate `f`
    /// whose arguments include one (_binds_open).
    priv fn _tests_open(self,
                        f:     *Declarations::FunctionDecl?,
                        e0:    *Expr,
                        d:     *Deduction,
                        depth: u32) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || depth > 16 {
            return false
        }

        if isa<ConstraintExpr>(e) {
            return self._open_param(cast<ConstraintExpr>(e), d) != &null
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            return self._tests_open(f, u->operand, d, depth + 1)
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            return self._tests_open(f, b->lhs, d, depth + 1)
                || self._tests_open(f, b->rhs, d, depth + 1)
        }

        return self._binds_open(unwrap!(f), d)
    }

    /// How open conjunct `c` reads in a note, and whether a bound on the
    /// open parameter can establish it: `'T' implements 'I'` can (the bound
    /// `T impl I`, in `bound` when `I` is nameable from this file, with
    /// `hidden` set when it is not), `'T' does not implement 'I'` and any
    /// other predicate cannot.
    pub fn open_conjunct_text(self,
                              c:      *Expr,
                              d:      *Deduction,
                              bound:  *string,
                              hidden: *bool) -> string {
        var *e? = self.tu.strip_parens(c)
        var neg = false
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
        if u != &null
            && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot) {
            neg = true
            e   = self.tu.strip_parens(u->operand)
        }

        var *ce? = dyn_cast_if_present<ConstraintExpr>(e)
        if ce == &null || is_null_addr(ce->rhs) {
            return ""
        }

        var *g? = self._open_param(ce, d)
        var *r? = self._subst(ce->rhs, d)
        if g == &null || r == &null {
            return ""
        }

        var ps  = self.tu.str(g)
        var rs  = self.tu.str(canon_unqual(r))
        var how = if (ce->is_derives()) => ("derive") else => "implement"
        if neg {
            return f"'{ps}' does not {how} '{rs}'"
        }

        var kw = if (ce->is_derives()) => ("derives") else => "impl"
        *bound = f"{ps} {kw} {rs}"
        var *rd? = self._record_of_bound(canon_unqual(r))
        if rd != &null && self.tu.fid_of(rd) != self.sc->ctx->fid {
            var v = rd->visibility
            if v == VisibilityKind::None {
                v = default_visibility_of(rd)
            }

            if v != VisibilityKind::Public {
                *hidden = true
            }
        }

        return f"'{ps}' {how}s '{rs}'"
    }

    /// The declaration bound type `t` names, or null.
    priv fn _record_of_bound(self, t: *Type?) -> *Decl? {
        if t == &null || !isa<RecordType>(t) {
            return &null
        }

        return NameLookup::representative(cast<RecordType>(t)->decl)
    }

    /// `T = i32, U = *A`: `owner`'s parameters as `d` binds them, those
    /// it binds.
    priv fn _bindings_text(self, owner: *Decl?, d: *Deduction) -> string {
        var s   = ""
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack {
                continue
            }

            var *x? = d->lookup(owner, gp->index)
            if x == &null {
                x = d->lookup(NameLookup::representative(owner), gp->index)
            }

            if x == &null {
                continue
            }

            if s.size() > 0 {
                s += ", "
            }

            var pn = self.tu.decl_name(gp)
            s += f"{pn} = {self.tu.str(x)}"
        }

        return s
    }

    /// The concrete argument `d` binds to the parameter conjunct `c`
    /// constrains, or null (a pack, an unbound or dependent argument).
    priv fn _constraint_arg(self, c: *ConstraintExpr, d: *Deduction) -> *Type? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self.tu.strip_parens(c->lhs),
        )

        if id == &null {
            return &null
        }

        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        var *x? = d->lookup(gp->owner, gp->index)
        if x == &null {
            x = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        if x == &null {
            return &null
        }

        var *cx? = self._canon(x)
        if cx == &null || cx->is_dependent() || cx->is_instantiation_dependent() {
            return &null
        }

        return canon_unqual(cx)
    }

    /// `: it has no 'copy'`, naming the first requirement of `iface` that
    /// `x` does not meet (a transfer requirement by its category), or "".
    priv fn _missing_text(self, x: *Type, iface: *Type?) -> string {
        var *row? = self.conforms(x, iface)
        if row == &null || row->ok {
            return ""
        }

        for var i: usize = 0; i < row->witnesses.size() && i < row->reqs.size(); ++i {
            if row->witnesses[i] != &null {
                continue
            }

            var *m? = dyn_cast<Declarations::FunctionDecl>(row->reqs[i])
            if m == &null {
                return ""
            }

            if m->transfer == Declarations::TransferKind::Copy {
                return ": it cannot be copied by a copy constructor"
            }

            if m->transfer == Declarations::TransferKind::Move {
                return ": it cannot be moved"
            }

            if decl_is_ctor_requirement(m) {
                return ""
            }

            return f": it has no '{self._req_name(m)}'"
        }

        return ""
    }

    /// Why `e` holds under `d`, when it is a conformance or a conjunction
    /// of them (the operand of a false `!`), or "".
    priv fn _why_true(self, e0: *Expr, d: *Deduction, depth: u32) -> string {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || depth >= 16 {
            return ""
        }

        var *ce? = dyn_cast<ConstraintExpr>(e)
        if ce != &null {
            var *x? = self._constraint_arg(ce, d)
            var *r? = self._subst(ce->rhs, d)
            if x == &null && r != &null && self._open_bound_holds(ce, d) {
                var how = if (ce->is_derives()) => ("derives") else => "implements"
                var *og? = self._open_param(ce, d)
                return f"'{self.tu.str(og)}' is bounded so that it {how} '{self.tu.str(canon_unqual(r))}'"
            }

            if x == &null || r == &null {
                return ""
            }

            var how = if (ce->is_derives()) => ("derives") else => "implements"
            return f"'{self.tu.str(x)}' {how} '{self.tu.str(canon_unqual(r))}'"
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            var l = self._why_true(b->lhs, d, depth + 1)
            var r = self._why_true(b->rhs, d, depth + 1)
            if l.size() > 0 && r.size() > 0 {
                return l + " and " + r
            }
        }

        return ""
    }

    /// Why predicate `e`, known false under `d`, is false: a conformance
    /// names the argument and the bound, a negated one says it holds, a
    /// disjunction gives both sides; anything else is false at the
    /// arguments it names.
    priv fn _why_false(self, e0: *Expr, d: *Deduction, depth: u32, const args: string) -> string {
        var *e? = self.tu.strip_parens(e0)
        if e != &null && depth < 16 && isa<ConstraintExpr>(e) {
            var *c  = cast<ConstraintExpr>(e)
            var *x? = self._constraint_arg(c, d)
            var *r? = self._subst(c->rhs, d)
            if x != &null && r != &null {
                var how = if (c->is_derives()) => ("derive") else => "implement"
                var why = f"'{self.tu.str(x)}' does not {how} '{self.tu.str(canon_unqual(r))}'"
                if !c->is_derives() {
                    why += self._missing_text(x, canon_unqual(r))
                }

                return why
            }
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
        if u != &null
            && depth < 16
            && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot) {
            var t = self._why_true(u->operand, d, depth + 1)
            if t.size() > 0 {
                return t
            }
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(e)
        if b != &null
            && depth < 16
            && (b->op_token.kind == TokenKind::OpPipePipe || b->op_token.kind == TokenKind::KwOr) {
            return self._why_false(b->lhs, d, depth + 1, args) + ", and " + self._why_false(
                b->rhs,
                d,
                depth + 1,
                args,
            )
        }

        if args.size() > 0 {
            return f"this is false for {args}"
        }

        return "this is false for these arguments"
    }

    /// The kind bounds `T: class` / `struct` / `enum` / `union`
    /// (generics.mdx: they restrict T to that category of declaration) at
    /// instance `e`. Without this check, `fn <T: class>
    /// f(x: T)` would accept `f(1)`. A dependent argument is the enclosing generic's
    /// to meet; `: type` (Duck) and no bound restrict nothing. SC292E.
    priv fn _kind_bounds_ok(self,
                            e:     *InstanceEntry,
                            prim:  *Decl,
                            at:    SourceRange,
                            chain: *InstanceEntry?) -> bool {
        var ok  = true
        var gps = decl_generic_params(prim)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack {
                continue
            }

            var kw = Self::_kind_keyword(gp->kind_bound)
            if kw.size() == 0 {
                continue
            }

            var *x? = self._arg_of(e, prim, gp)
            if x == &null || x->is_dependent() || x->is_instantiation_dependent() {
                continue
            }

            if Self::_kind_of_type(x) == gp->kind_bound {
                continue
            }

            var xs = self.tu.str(x)
            var gn = self.sc->ctx->get_spelling(gp->name)
            var ar = if (kw == "enum") => ("an") else => "a"
            var bd = self.sc->diag->report(
                DiagID::SC292E,
                at.start,
                f"'{xs}' is not {ar} {kw}, so it cannot be '{gn}'",
            )

            bd.first(at)
            var nat = if (gp->kind_bound_range.is_valid()) => (gp->kind_bound_range)
                      else => gp->range
            bd.note(
                DiagCode(DiagID::SC292N),
                nat.start,
                f"'{gn}' is bounded '{gn}: {kw}' here",
            )->child_first(nat)
            if chain != &null {
                self.chain_notes(&bd, chain)
            }

            bd.emit()
            ok = false
        }

        return ok
    }

    /// The keyword a restricting kind bound is written with, or "".
    priv static fn _kind_keyword(k: Declarations::GenericParamKindBound) -> string {
        match k {
            case Declarations::GenericParamKindBound::Class {
                return "class"
            } case Declarations::GenericParamKindBound::Struct {
                return "struct"
            } case Declarations::GenericParamKindBound::Enum {
                return "enum"
            } case Declarations::GenericParamKindBound::Union {
                return "union"
            } default {
                return ""
            }
        }

        return ""
    }

    /// The kind bound canonical `t` meets: the declaration behind a record
    /// type, Any for every other type (a builtin, a pointer, `T?`, ...).
    priv static fn _kind_of_type(t: *Type) -> Declarations::GenericParamKindBound {
        var *c? = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return Declarations::GenericParamKindBound::Any
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return Declarations::GenericParamKindBound::Any
        }

        if isa<Declarations::ClassDecl>(d) {
            return Declarations::GenericParamKindBound::Class
        }

        if isa<Declarations::StructDecl>(d) {
            return Declarations::GenericParamKindBound::Struct
        }

        if isa<Declarations::EnumDecl>(d) {
            return Declarations::GenericParamKindBound::Enum
        }

        if isa<Declarations::UnionDecl>(d) {
            return Declarations::GenericParamKindBound::Union
        }

        return Declarations::GenericParamKindBound::Any
    }

    /// Every `derives` conjunct of `e`, in clause order (_impl_bounds' other
    /// half).
    priv fn _derives_bounds(self, e: *Expr?, out: *[*ConstraintExpr]) {
        var cs: [*ConstraintExpr]
        constraint_conjuncts(e, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if cs[i]->is_derives() {
                out->push(cs[i])
            }
        }
    }

    /// Conjunct `at` (`P impl I`) of partial specialization `spec`'s
    /// clause, `spec`'s parameters at `binds` (InstanceEntry::pattern_args
    /// layout): 1 holds, 0 does not, -1 undecided (an argument that is
    /// still dependent, a witness this file cannot see). The answer the
    /// registry selects by (PartialOracle).
    pub fn partial_conjunct(self, spec: *Decl, at: *Expr, const binds: [*Type?]) -> i32 {
        var *c? = dyn_cast_if_present<ConstraintExpr>(self.tu.strip_parens(at))
        if c == &null {
            return -1
        }

        var d = Deduction(self.sc, &null)
        d.bind_partial(spec, binds)
        // The selection is kept, so a yes that rests on an open question is
        // no answer to it
        var *q   = &self.sc->open_rows
        var m    = q->mark()
        var v    = self._constraint_vp(c, &d)
        var open = q->rests != usize::MAX || q->given != usize::MAX
        q->keep(m)
        if !v.known || open {
            return -1
        }

        return if (v.v != 0) => (1) else => 0
    }

    /// `sizeof` or `alignof` node `at` of partial specialization `spec`'s
    /// clause, `spec`'s parameters at `binds`: the number, -1 where Sema
    /// does not know the layout here (a C++ type, a generic instance that is
    /// not zero-sized, a class with a base). The size of a plain record is
    /// the one a type reads (ConstEval::measure).
    pub fn partial_measure(self, spec: *Decl, at: *Expr, const binds: [*Type?]) -> i64 {
        var is_size = isa<SizeOfExpr>(at)
        if !is_size && !isa<AlignOfExpr>(at) {
            return -1
        }

        var *ta = if (is_size) => (cast<SizeOfExpr>(at)->type_arg)
                  else => cast<AlignOfExpr>(at)->type_arg
        if is_null_addr(ta) || ta->canonical == &null {
            return -1
        }

        var d = Deduction(self.sc, &null)
        d.bind_partial(spec, binds)
        var *t? = d.substitute(ta->canonical)
        if t == &null || unwrap!(t)->is_dependent() || unwrap!(t)->is_instantiation_dependent() {
            return -1
        }

        return self._measured(unwrap!(t), is_size, true)
    }

    /// The size of `t`, or its alignment, -1 where ConstEval::measure does
    /// not know the layout here. `pin` as there.
    priv fn _measured(self, t: *Type, is_size: bool, pin: bool) -> i64 {
        // a zero-sized type's size is 0 whatever it is (AST/ZeroSized.k)
        if is_size && self.tu.is_zero_sized(t) {
            return 0
        }

        var sz: u64 = 0
        var al: u64 = 0
        if !ConstEval(self.sc).measure(t, &sz, &al, pin) {
            return -1
        }

        return ((if (is_size) => (sz) else => al) as i64)
    }

    /// The answer the registry selects by for node `at` of `spec`'s clause
    /// (PartialOracle::answer): a conjunct's, or a size query's.
    pub fn partial_answer(self, spec: *Decl, at: *Expr, const binds: [*Type?]) -> i64 {
        if isa<SizeOfExpr>(at) || isa<AlignOfExpr>(at) {
            return self.partial_measure(spec, at, binds)
        }

        return self.partial_conjunct(spec, at, binds) as i64
    }

    /// Instance `e`'s partial selection, final: the conformance conjuncts
    /// it waits on answered, and each one that was assumed while types
    /// were still being resolved (PartialQuestions::early) asked for real.
    /// An assumed answer that was wrong changed which body a type already
    /// read (`X<A>::Member` in a declaration): SC158E at the use, with the
    /// conjunct. The selection is corrected either way.
    priv fn _settle_selection(self, e: *InstanceEntry, use_at: SourceRange) {
        self.sc->settle_entry(e)
        if !e->provisional {
            return
        }

        var qs = PartialQuestions()
        self.sc->instances->answered(e, &qs)
        var wrong: usize = usize::MAX
        for var i: usize = 0; i < qs.at.size(); ++i {
            if !qs.early[i] {
                continue
            }

            var binds: [*Type?]
            qs.binds_of(i, &binds)
            var v = self.partial_conjunct(qs.spec[i], qs.at[i], binds)
            // Assumed to hold and it does not: the report below. One that
            // cannot be decided is _check_selection's, for a concrete
            // instance only.
            if v == 0 && wrong == usize::MAX {
                wrong = i
            }

            qs.v[i]     = v
            qs.early[i] = false
        }

        self.sc->instances->settle(e, &qs, true)
        if wrong == usize::MAX {
            return
        }

        var at = use_at
        if !at.start.is_valid() {
            at = qs.at[wrong]->range
        }

        var b = self.sc->diag->report(
            DiagID::SC158E,
            at.start,
            f"a type names a member of '{self.inst_name(e)}' where the conformance that selects its partial specialization cannot be tested yet, and the conformance does not hold",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC158N),
            qs.at[wrong]->range.start,
            "this conformance; while types are being resolved it is taken to hold, so name the member where the argument conforms, or select the specialization by the argument's pattern",
        )->child_first(qs.at[wrong]->range)

        self.chain_notes(&b, e)
        b.emit()
    }

    /// Live record instance `e`'s lifecycle (Compiler/Spec/Ownership.md#instances-of-generic-records): a rule its
    /// generic class's declaration could not decide (an Unknown fact) that
    /// the instance's own facts fail, reported at its use with its chain
    /// (D6). Once per build, with the bounds; a failure the declaration
    /// shows is the declaration's, never repeated here (instance_failures).
    /// The partial selection of a live instance, at its use, unless T
    /// already reported it at a written type (TypeResolve): two partials
    /// that tie, or one whose `requires` clause the registry could not
    /// decide at these arguments (Compiler/Spec/Generics.md#where-groups-on-generic-functions). An expression head
    /// (`Fit<Big> { ... }`) mints its instance where T never sees it.
    priv fn _check_selection(self, e: *InstanceEntry?) {
        if e == &null {
            return
        }

        self._settle_selection(e, e->use_at)
        if !e->use_at.start.is_valid() {
            return
        }

        if e->ambiguous_a != &null && self.sc->instances->claim(e, InstanceLatch::Ambiguity) {
            var b = self.sc->diag->report(
                DiagID::SC157E,
                e->use_at.start,
                f"ambiguous partial specializations of '{self.tu.decl_name(e->primary)}' for these arguments",
            )

            b.first(e->use_at)
            b.note(
                DiagCode(DiagID::SC157N),
                unwrap!(e->ambiguous_a)->range.start,
                "matches this partial specialization",
            )

            b.note(
                DiagCode(DiagID::SC157N),
                unwrap!(e->ambiguous_b)->range.start,
                "and this one, and neither is more specialized than the other",
            )

            self.chain_notes(&b, e)
            b.emit()
        }

        if e->undecided != &null && self.sc->instances->claim(e, InstanceLatch::Undecided) {
            var b = self.sc->diag->report(
                DiagID::SC158E,
                e->use_at.start,
                f"cannot decide whether a partial specialization of '{self.tu.decl_name(e->primary)}' applies to these arguments",
            )

            b.first(e->use_at)
            b.note(
                DiagCode(DiagID::SC158N),
                unwrap!(e->undecided)->range.start,
                self.sc->undecided_partial_note(e),
            )

            self.chain_notes(&b, e)
            b.emit()
        }
    }

    /// `__builtin_dynamic_size<T>` / `_align<T>` at a T that is polymorphic
    /// with no virtual destructor: what p points at may be a larger derived
    /// class, and nothing at run time says which (only a virtual destructor
    /// gives T the hidden `__kairo_layout()`, InterfaceEmitter). Deleting
    /// through such a base is already undefined. Reported at the use, with
    /// its chain, usually `destroy<T>`'s caller. A fact still Unknown is
    /// left to the intrinsic's C++ static_assert.
    priv fn _check_dynamic_layout(self, e: *InstanceEntry?) {
        if e == &null
            || e->primary == &null
            || !isa_and_present<Declarations::FunctionDecl>(e->primary) {
            return
        }

        if !self._is_lang(e->primary, WellKnownType::DynamicSize)
            && !self._is_lang(e->primary, WellKnownType::DynamicAlign) {
            return
        }

        if !e->use_at.start.is_valid() || e->args.size() != 1 {
            return
        }

        var *t? = self._canon(e->args[0])
        if t == &null
            || !isa<RecordType>(t)
            || t->is_dependent()
            || t->is_instantiation_dependent() {
            return
        }

        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            t,
            "ConformanceChecking",
        )

        if f.polymorphic != LifecycleTri::Yes || f.virtual_dtor != LifecycleTri::No {
            return
        }

        var ts = self.tu.str(t)
        var b = self.sc->diag->report(
            DiagID::SC159E,
            e->use_at.start,
            f"'{self.inst_name(e)}' needs the layout of what a '*{ts}' points at, but '{ts}' is polymorphic and has no virtual destructor",
        )

        b.first(e->use_at)
        var *rd? = cast<RecordType>(t)->decl
        if rd != &null {
            b.note(
                DiagCode(DiagID::SC159N),
                rd->range.start,
                f"declare 'virtual fn op finally(self)' in '{ts}'",
            )->child_first(rd->range)
        }

        self.chain_notes(&b, e)
        b.emit()
    }

    priv fn _check_facts(self, e: *InstanceEntry?) {
        if e == &null || e->primary == &null {
            return
        }

        if !e->use_at.start.is_valid() {
            return
        }

        var fails: [LifecycleFailure]
        if !isa_and_present<Declarations::FunctionDecl>(e->primary) {
            lifecycle_of(self.sc)->instance_failures(e, &fails)
        }

        self._undestroyable_values(unwrap!(e), &fails)
        self._unmovable_values(unwrap!(e), &fails)
        for var i: usize = 0; i < fails.size(); ++i {
            var *x = &fails[i]
            var b = self.sc->diag->report(x->id, e->use_at.start, x->msg.copy())
            b.first(e->use_at, f"'{self.inst_name(e)}' is instantiated here")
            x->put_notes(&b)
            self.chain_notes(&b, e)
            b.emit()
        }
    }

    /// A value in `e`'s body (a function's, or a record's methods') whose
    /// type is a parameter that `e`'s arguments make undestroyable
    /// (DestructibleCheck::instance_failures). Only asked when an argument
    /// itself cannot be destroyed: nothing a body builds from destroyable
    /// arguments is undestroyable.
    priv fn _undestroyable_values(self, e: *InstanceEntry, out: *[LifecycleFailure]) {
        if e->is_explicit {
            return
        }

        // A builtin or std pattern (`[Pin]`, `move<Pin>`) is only reached
        // from user code that already names the type: that site is the
        // error, the library's own body can't be fixed by the user.
        if decl_in_library(e->primary) {
            return
        }

        // A record instance that cannot be destroyed itself (`Box<Pin>`) is
        // the error wherever it is held by value; its own members holding
        // `Self` or `T` are only that, said again inside its body.
        if !isa_and_present<Declarations::FunctionDecl>(e->primary)
            && e->decl != &null
            && lifecycle_of(self.sc)->facts_of(unwrap!(e->decl))->destructible == LifecycleTri::No {
            return
        }

        var any = false
        for var i: usize = 0; i < e->args.size() && !any; ++i {
            var *a? = e->args[i]
            if a != &null && !unwrap!(a)->is_dependent() {
                any = lifecycle_of(self.sc)->facts_of_type(a).destructible == LifecycleTri::No
            }
        }

        if !any {
            return
        }

        var pattern_args: [*Type?]
        var *body?                 = self.instance_body(e, &pattern_args)
        var d                      = Deduction(self.sc, &null)
        self.bind_body(&d, e, body, pattern_args, false)
        var skip = llvm::DenseSet<u64>()
        self.untaken_branches(body, &d, &skip)
        DestructibleCheck(self.sc).instance_failures(
            body,
            &d,
            self.inst_name(e),
            out,
            &skip,
        )
    }

    /// An instance that holds by value, in a parameter, result, local or
    /// field of its generic, a value of a parameter its arguments make
    /// unmovable (a NON_TRANSFER type): every type parameter may be moved
    /// (generics.mdx, Implicit capabilities), so the instance is SC051E at
    /// its use, as a moved NON_TRANSFER value is (unmovable_failure), never
    /// a deleted constructor clang finds in its body. Which values the
    /// generic holds is DestructibleCheck's walk, the same as for a type
    /// that cannot be destroyed. A builtin or std pattern is skipped as in
    /// _undestroyable_values, and nothing here moves: an imported template
    /// (clang's to instantiate, its `const T&` is a reference), a pack (it
    /// forwards its arguments), a C++ reference parameter or result. An
    /// argument that is a copy-only class (copy_only_record) is SC001E where
    /// the generic has a `@move` parameter of that type.
    priv fn _unmovable_values(self, e: *InstanceEntry, out: *[LifecycleFailure]) {
        if e->is_explicit
            || decl_in_library(e->primary)
            || e->primary == &null
            || decl_is_imported(NameLookup::representative(unwrap!(e->primary))) {
            return
        }

        var any = false
        for var i: usize = 0; i < e->args.size() && !any; ++i {
            any = cannot_move(self.sc, e->args[i]) || copy_only_record(self.sc, e->args[i]) != &null
        }

        if !any {
            return
        }

        var pattern_args: [*Type?]
        var *body?                 = self.instance_body(e, &pattern_args)
        var d                      = Deduction(self.sc, &null)
        self.bind_body(&d, e, body, pattern_args, false)
        var skip = llvm::DenseSet<u64>()
        self.untaken_branches(body, &d, &skip)
        DestructibleCheck(self.sc).instance_unmovable(
            body,
            &d,
            self.inst_name(e),
            out,
            &skip,
        )
    }

    /// THE discovery fixpoint (Compiler/Spec/Generics.md#m1-enumeration): walk every live instance's reach,
    /// a batch at a time in worklist (mint) order, until a walk makes nothing
    /// new live. Run at the end of each TU's checks, and again by M1, where
    /// it finds the worklist empty unless something after the checks made an
    /// instance live. A chain longer than --cmax-generic-depth is an error
    /// (_too_deep), never a silent stop.
    fn discover(self) {
        var *reg = self.sc->instances
        if is_null_addr(reg) {
            return
        }

        var batch: [*InstanceEntry]
        reg->drain(&batch)
        // M1's pass is a fresh one: a row's member lookup needs the
        // extension index run() builds.
        if batch.size() > 0 && !self._indexed {
            self.ml.index_extensions()
            self._indexed = true
        }

        while batch.size() > 0 || self._owed.size() > 0 {
            for var i: usize = 0; i < batch.size(); ++i {
                reg->set_checked(batch[i])
                self._walk(batch[i])
            }

            // A walk may queue more: the list grows under this loop.
            for var i: usize = 0; i < self._owed.size(); ++i {
                var *e? = self._owed[i].e
                var at  = self._owed[i].at
                if e != &null && self._owners_live(i) {
                    self._walk(unwrap!(e), at)
                }
            }

            self._owed.clear()

            batch.clear()
            reg->drain(&batch)
        }
    }

    /// Every owner of owed walk `i` is live, made so here below the use when
    /// nothing named it yet: `Mid<T> derives Holder<T>` reaches Holder<i64>
    /// through no expression's type. False for one whose bounds fail, or past
    /// the depth limit: the body is not walked there, which is what ends a
    /// member that calls itself on an ever larger record.
    priv fn _owners_live(self, i: usize) -> bool {
        var *e? = self._owed[i].e
        if e == &null {
            return false
        }

        var *via?                    = self._owed[i].via
        var site                     = self._owed[i].site
        var owners: [*InstanceEntry]
        var known:  [*InstanceEntry]
        self.sc->instances->owner_reach_of(
            unwrap!(e),
            self._owed[i].at,
            &owners,
            &known,
        )

        for var k: usize = 0; k < owners.size(); ++k {
            var *o = owners[k]
            if o->depth == 0 {
                if via == &null {
                    self._check_instance(o, site)
                } else if unwrap!(via)->depth < self._depth_limit()
                    && self.sc->instances->mark_live(
                        o,
                        SourceRange::invalid(),
                        via,
                        site,
                    ) {
                    self._check_bounds(o)
                }
            }

            if o->depth == 0 || o->failed {
                return false
            }
        }

        return true
    }

    /// Instance `e`'s argument for `gp`, a parameter of `prim` or of its
    /// extension: instance arguments run in Speller::template_params order,
    /// an extension's first.
    priv fn _arg_of(self,
                    e:    *InstanceEntry,
                    prim: *Decl,
                    gp:   *Declarations::GenericParamDecl) -> *Type? {
        var off: usize = 0
        var *x?        = decl_extension_of(prim)
        if x != &null {
            var eps = decl_generic_params(x)
            for var i: usize = 0; i < eps.size(); ++i {
                if eps[i] == gp {
                    off = i
                    return if (off < e->args.size()) => (canon_unqual(e->args[off])) else => &null
                }
            }

            off = eps.size()
        }

        var k = off + (gp->index as usize)
        return if (k < e->args.size()) => (canon_unqual(e->args[k])) else => &null
    }

    /// The declaration whose body instance `e` takes: for a record laid out
    /// by a partial specialization, that partial, with `pattern_args` what
    /// its pattern bound its parameters to; else `e`'s primary. The
    /// partial has the instance's members and no others: the primary's are
    /// never instantiated for it, and what they name at these arguments
    /// (`[T]` of the primary at `T = const X`) is no instance of the
    /// program. The partial and its bindings come from one locked read: a
    /// front's register_partial re-selects the entry under the write lock.
    /// Only a record's own node maps to its entry, and a null decl has no
    /// selection. An explicit specialization of a record is not this: callers
    /// that read the pattern's tree test InstanceEntry::is_explicit
    /// themselves. A function instance shares its primary's decl, so its
    /// specialization at the same arguments is found here (fn_spec_for).
    pub fn instance_body(self, e: *InstanceEntry, pattern_args: *[*Type?]) -> *Decl? {
        var *prim? = e->primary
        if prim == &null {
            return prim
        }

        if isa<Declarations::FunctionDecl>(prim) {
            var key = unwrap!(prim) as usize as u64
            if self._unspecialized.contains(key) {
                return prim
            }

            var specs: [*Decl]
            Speller::fn_specs_of(prim, &specs, self.sc->instances)
            if specs.size() == 0 {
                self._unspecialized.insert(key)
                return prim
            }

            var *spec? = Speller::fn_spec_for(
                prim,
                &e->args,
                self.sc->instances,
            )

            return if (spec != &null) => (spec) else => prim
        }

        if e->decl == &null {
            return prim
        }

        var *pat? = self.sc->selected_partial(e->decl, pattern_args)
        return if (pat != &null) => (pat) else => prim
    }

    /// `d` bound to instance `e`'s arguments at `body`, what instance_body
    /// gave with `pattern_args`: at the primary, `e`'s own arguments
    /// (`packs` as Substitution::bind_instance_args); at a partial, its own
    /// parameters at what its pattern bound them to (`T` of
    /// `Slice<const T>` is `X` for `Slice<const X>`).
    pub fn bind_body(self,
                     d:                  *Deduction,
                     e:                  *InstanceEntry,
                     body:               *Decl?,
                     const pattern_args: [*Type?],
                     packs:              bool) {
        if body == &null {
            return
        }

        if body == e->primary {
            d->bind_instance_args(body, e->args, packs)
            return
        }

        var *br? = NameLookup::representative(body)
        if br != &null {
            d->bind_partial(br, pattern_args)
        }
    }

    /// Walk live `e`'s primary's body (a record's: its methods, and its
    /// fields' types) for the dependent uses that become instances
    /// under `e`'s arguments. Each is minted, linked (InstanceEntry::reached:
    /// every plan holding `e` homes or `extern`s it, and admits its rows,
    /// Compiler/Spec/Witnesses.md#emission) and made live one hop below `e`, which checks its
    /// bounds; its own reach is the worklist's next batch. The cycle state
    /// is the entry's (`checked`), never the decl's: every function instance
    /// shares its primary's decl.
    ///
    /// With `at`, member template `e` on the receiver of its on_owners[at]:
    /// the record's parameters are bound too, and the reach is recorded for
    /// that receiver. What it makes live hangs below the deepest of `e` and
    /// the owners: `e`'s depth is one for every receiver, so a body that
    /// calls itself on `Holder<*T>` would never meet the depth limit.
    priv fn _walk(self, e: *InstanceEntry, at: usize = usize::MAX) {
        var *prim? = e->primary
        if prim == &null {
            return
        }

        var pattern_args: [*Type?]
        var *body?                 = self.instance_body(e, &pattern_args)

        var uses  = _NestedUses()
        var taken = _NestedUses()
        self._collect_uses(e, unwrap!(prim), body, &uses)
        if uses.calls.size() == 0
            && uses.choices.size() == 0
            && uses.ops.size() == 0
            && uses.fn_values.size() == 0
            && uses.atomics.size() == 0
            && uses.bound_cmps.size() == 0
            && uses.types.size() == 0
            && uses.tests.size() == 0
            && uses.ifs.size() == 0 {
            return
        }

        var d = Deduction(self.sc, &null)
        self.bind_body(&d, e, body, pattern_args, false)
        self._into    = e
        self._into_at = at
        var *from = e
        if at != usize::MAX {
            var owners: [*InstanceEntry]
            var known:  [*InstanceEntry]
            self.sc->instances->owner_reach_of(e, at, &owners, &known)
            for var i: usize = 0; i < owners.size(); ++i {
                var *o               = owners[i]
                var oargs:  [*Type?]
                var *obody?          = self.instance_body(o, &oargs)
                self.bind_body(&d, o, obody, oargs, false)
                if o->depth > from->depth {
                    from = o
                }
            }
        }

        self._settle(&uses, &d)
        self._judge_atomics(e, &uses, &d)
        self._ask_tests(e, &uses, &d, &taken)
        self._reach_alone(from, &uses)
        self._reach_alone(from, &taken)
        if self._reach_cmps(e, unwrap!(prim), &uses, &d) {
            self._reach_uses(from, &uses, &d)
        }
    }

    /// Walks, for each choice in `uses`, the value its field takes where `d`
    /// binds the body's parameters: the one in the number type the field has
    /// there, else the value as it is typed in the body.
    priv fn _settle(self, uses: *_NestedUses, d: *Deduction) {
        // a value walked here may hold braces with choices of their own
        for var i: usize = 0; i < uses->choices.size(); ++i {
            var c    = uses->choices[i]
            var *of? = d->substitute(self._canon(c.of))
            var *fd? = dyn_cast_if_present<Declarations::FieldDecl>(c.field)
            var *own? = if (fd != &null) => (self.tu.field_named(
                            self.tu.record_decl(of),
                            self.sc->ctx->get_spelling(fd->name),
                        ))
                        else => &null
            var *t? = if (own != &null && own->type_ != &null) => (Substitution(
                          self.sc,
                      ).member_through(of, unwrap!(own->type_)->canonical))
                      else => &null
            self._settle_at(uses, unwrap!(c.value), c.forms, t, d)
        }
    }

    /// _settle for `e`, which is given to a field, or part of one, of type `t`.
    priv fn _settle_at(self,
                       uses:  *_NestedUses,
                       e:     *Expr,
                       forms: FrozenList<ValueForm>,
                       t:     *Type?,
                       d:     *Deduction) {
        for var i: usize = 0; i < forms.size(); ++i {
            var *v = forms.get(i)
            if !v->dropped
                && v->of == e
                && v->number == canon_unqual(t)
                && !any_drops(self.sc, v->open, d) {
                self._walk_alone(uses, v->value)
                return
            }
        }

        var *l? = dyn_cast_if_present<ListLiteralExpr>(self.tu.strip_parens(e))
        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        if l != &null && a != &null && !forms.is_empty() {
            uses->visit_expr(l)
            for var i: usize = 0; i < l->elements.size(); ++i {
                self._settle_at(uses, l->elements[i], forms, a->element, d)
            }

            return
        }

        var *n? = dyn_cast<IfExpr>(e)
        if n == &null || n->field_of == &null {
            uses->dispatch_expr(e)
            return
        }

        // of an element, the choice has the field's own type
        while a != &null {
            t = a->element
            a = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        }

        for var i: usize = 0; i < n->numbers.size(); ++i {
            if n->numbers[i] == canon_unqual(t) && !any_drops(self.sc, n->open, d) {
                self._walk_alone(uses, n->arm(i))
                return
            }
        }

        uses->dispatch_expr(n->else_expr)
    }

    priv fn _walk_alone(self, uses: *_NestedUses, e: *Expr) {
        var was = uses->alone
        uses->alone = true
        uses->dispatch_expr(e)
        uses->alone = was
    }

    /// Makes live, below `from`, the instances that the values `uses` walked alone
    /// name outright.
    priv fn _reach_alone(self, from: *InstanceEntry, uses: *_NestedUses) {
        for var i: usize = 0; i < uses->alone_of.size(); ++i {
            var *e = uses->alone_of[i]
            var at = uses->alone_at[i]
            if e->dep_args {
                continue
            }

            self.sc->instances->add_reach(self._into, e, self._into_at)
            if e->depth == 0 && from->depth >= self._depth_limit() {
                self._too_deep_at(from, self._spell(unwrap!(e->primary), &e->args), at)
                return
            }

            if self.sc->instances->mark_live(
                e,
                SourceRange::invalid(),
                from,
                at,
            ) {
                self._check_bounds(e)
            }
        }
    }

    /// What instance `e`'s `body` (instance_body) uses: a function's, or a
    /// record's methods' and its fields' types.
    priv fn _collect_uses(self, e: *InstanceEntry, prim: *Decl, body: *Decl?, uses: *_NestedUses) {
        if isa<Declarations::FunctionDecl>(prim) {
            uses->dispatch_decl(body)
        } else {
            var ms         = self._methods_of(body)
            var rt: *Type? = null
            if e->decl != &null {
                rt = self.sc->types->record(e->decl, unsafe &e->args)
            }

            for var i: usize = 0; i < ms.size(); ++i {
                if !is_null_addr(ms[i]) && !self.dropped_at(ms[i], rt) {
                    uses->dispatch_decl(ms[i])
                }
            }

            // The fields' types are instantiated with the record (C++ checks a
            // constrained template's bounds even where it is only named, as
            // behind a pointer), and a field is no method's use.
            var fs = self._fields_of(body)
            for var i: usize = 0; i < fs.size(); ++i {
                var *f = fs[i]
                if is_null_addr(f) {
                    continue
                }

                // An initializer is C++ in the record itself, so the record
                // carries the rows of its tests.
                uses->tests_only = true
                uses->dispatch_expr(f->init)
                uses->tests_only = false
                if f->type_ == &null {
                    continue
                }

                var *ft? = self._canon(f->type_)
                if ft == &null || !ft->is_dependent() {
                    continue
                }

                uses->types.push(unwrap!(f->type_))
                uses->type_at.push(f->range)
            }
        }
    }

    /// The rows of the conformances the tests of `e`'s body ask for, `uses`
    /// read at `d`. A test is the interface's concept in C++, which is true
    /// of a conformance the compiler or an extension provides only where the
    /// witness is emitted, and it is emitted only where an instance carries
    /// the row: without it the test is silently false. A generic the taken
    /// branch names is never live through `e` (_NestedUses), so what it asks
    /// in its own body is `e`'s to carry too, followed here without making
    /// anything live.
    ///
    /// shortcut: a branch whose condition only C++ decides gives its own
    /// tests and not those of the generics it names, since a recursion
    /// such a condition ends would not end here; follow them once _vp
    /// decides value parameters and record layouts.
    ///
    /// `taken` gets what those branches name.
    priv fn _ask_tests(self,
                       e:     *InstanceEntry,
                       uses:  *_NestedUses,
                       d:     *Deduction,
                       taken: *_NestedUses) {
        var rows: [*ConformanceRow]
        self._asked.clear()
        var any       = self._ask_in(e, e, uses, d, &rows, taken)
        var i:  usize = 0
        while i < self._asked.size() && i < ASKED_MAX {
            var *a = self._asked[i]
            i += 1
            if a->primary == &null {
                continue
            }

            var pattern_args: [*Type?]
            var *body?                 = self.instance_body(a, &pattern_args)
            var inner                  = _NestedUses()
            var below                  = _NestedUses()
            self._collect_uses(a, unwrap!(a->primary), body, &inner)
            var ad = Deduction(self.sc, &null)
            self.bind_body(&ad, a, body, pattern_args, false)
            self._settle(&inner, &ad)
            // A live one is judged in its own walk.
            if a->depth == 0 {
                self._judge_atomics(e, &inner, &ad)
            }

            any = self._ask_in(e, a, &inner, &ad, &rows, &below) || any
            self._ask_uses(a, &inner, &ad)
        }

        // No test anywhere below: no other instance looks here again.
        if !any && i == self._asked.size() {
            for var k: usize = 0; k < i; ++k {
                self._testless.insert(self._asked[k] as usize as u64)
            }
        }

        if rows.size() > 0 {
            self.sc->instances->add_rows(e, &rows)
        }
    }

    /// _ask_tests for one body: the rows of its own tests, and the generics
    /// its taken branches name, collected in `taken`, queued in `_asked`. True
    /// when it has a test. `root` is the live instance that leads to `e`.
    priv fn _ask_in(self,
                    root:  *InstanceEntry,
                    e:     *InstanceEntry,
                    uses:  *_NestedUses,
                    d:     *Deduction,
                    rows:  *[*ConformanceRow],
                    taken: *_NestedUses) -> bool {
        for var i: usize = 0; i < uses->ifs.size(); ++i {
            self._take_branch(uses->ifs[i], d, taken)
        }

        // A taken branch's own `eval if`s join the list as they are found.
        for var i: usize = 0; i < taken->ifs.size(); ++i {
            self._take_branch(taken->ifs[i], d, taken)
        }

        self._settle(taken, d)
        for var i: usize = 0; i < uses->tests.size(); ++i {
            self._constraint_vp_at(uses->tests[i], d, 0, rows)
        }

        for var i: usize = 0; i < taken->tests.size(); ++i {
            self._constraint_vp_at(taken->tests[i], d, 0, rows)
        }

        self._judge_atomics(root, taken, d)
        self._ask_uses(e, taken, d)
        return uses->tests.size() > 0 || taken->tests.size() > 0
    }

    /// The calls of an atomic's methods in `uses`, read at `d`. Such a call
    /// becomes a helper's, so no member with its clause is left for the
    /// backend to refuse at an instance. Reported at the use of `root`.
    priv fn _judge_atomics(self, root: *InstanceEntry, uses: *_NestedUses, d: *Deduction) {
        for var i: usize = 0; i < uses->atomics.size(); ++i {
            var *c = uses->atomics[i]
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                callee_decl(c),
            )

            var *rt? = self._canon(self._call_receiver(c))
            // A receiver known in the body was judged where it is written.
            if f == &null || rt == &null || !rt->is_dependent() {
                continue
            }

            var *at? = canon_unqual(d->substitute(rt))
            if at == &null || at->is_dependent() || at->is_instantiation_dependent() {
                continue
            }

            var key = (c as usize as u64) * 31 + (unwrap!(at) as usize as u64)
            if self._judged.contains(key) {
                continue
            }

            self._judged.insert(key)
            // `Atomic<T, D>`
            var args = self.tu.record_args(at)
            var why = atomic_move_error(
                &self.tu,
                c->helper_call,
                self._req_name(unwrap!(f)),
                args[0],
                args[1],
            )

            if why.size() == 0 {
                self._check_member_requires_on(
                    unwrap!(f),
                    at,
                    c->range,
                    &null,
                    &null,
                    root,
                )

                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC515E,
                self._used_at(root, c->range).start,
                why,
            )

            self._at_instance(&b, root, c->range)
            b.emit()
        }
    }

    /// The branch `eval if` chain `n` takes at `d`, collected into `out`.
    /// From a condition this cannot decide on, only the tests.
    priv fn _take_branch(self, n: *Statements::ConditionalStmt, d: *Deduction, out: *_NestedUses) {
        var *c = n
        while true {
            var saved = self._in_body
            self._in_body = true
            var v = self._vp(c->cond, d, 0)
            self._in_body = saved
            if !v.known || v.v != 0 {
                out->tests_only = !v.known
                out->dispatch_stmt(c->then_)
                if !v.known && c->else_ != &null {
                    out->dispatch_stmt(c->else_)
                }

                out->tests_only = false
                return
            }

            var *next? = dyn_cast_if_present<Statements::ConditionalStmt>(
                c->else_,
            )

            if next == &null {
                if c->else_ != &null {
                    out->dispatch_stmt(c->else_)
                }

                return
            }

            c = next
        }
    }

    /// The instances `uses` name at `d`, queued for _ask_tests.
    priv fn _ask_uses(self, e: *InstanceEntry, uses: *_NestedUses, d: *Deduction) {
        self._asking = true
        self._reach_uses(e, uses, d)
        self._asking = false
    }

    priv fn _ask(self, e: *InstanceEntry) {
        if !e->failed && !(e in self._asked) && !self._testless.contains(e as usize as u64) {
            self._asked.push(e)
        }
    }

    /// The comparisons in `uses` at instance `e` of `prim`, `d` binding its
    /// parameters. A dependent tuple's `==` needs the Eq row of the tuple this
    /// instance makes of it, as a bound's operator needs the bound's; an eval
    /// fn takes only an operator that runs at compile time. False after a
    /// tuple with no Eq was reported.
    priv fn _reach_cmps(self,
                        e:    *InstanceEntry,
                        prim: *Decl,
                        uses: *_NestedUses,
                        d:    *Deduction) -> bool {
        var rows: [*ConformanceRow]
        for var i: usize = 0; i < uses->bound_cmps.size(); ++i {
            var *x? = self._dependent_tuple(uses->bound_cmps[i], d)
            if x == &null {
                continue
            }

            var *iface? = self.tu.eq_iface()
            var *row?   = self.conforms(x, iface)
            if row == &null || !row->ok {
                self._report(e->use_at, &null, unwrap!(x), iface, row, e)
                return false
            }

            rows.push(unwrap!(row))
        }

        if rows.size() > 0 {
            self.sc->instances->add_rows(e, &rows)
        }

        var *pf? = dyn_cast<Declarations::FunctionDecl>(prim)
        if pf != &null && pf->is_eval() && !e->is_explicit {
            for var i: usize = 0; i < uses->bound_cmps.size(); ++i {
                self._check_eval_op(e, d, uses->bound_cmps[i])
            }
        }

        return true
    }

    /// The instances `uses` name at `d`, reached from `from` and made live
    /// one hop below it; only queued while `_asking`.
    priv fn _reach_uses(self, from: *InstanceEntry, uses: *_NestedUses, d: *Deduction) {
        for var i: usize = 0; i < uses->calls.size(); ++i {
            var *c = uses->calls[i]
            if c->dep_args.size() == 0 && !decl_is_requirement(callee_decl(c)) {
                self._use_on(
                    c->instance,
                    self._owner_type(c),
                    c->range,
                    d,
                    from,
                )

                continue
            }

            if !self._reach_dependent(
                from,
                d,
                callee_decl(c),
                c->instance,
                c->dep_args,
                c->range,
                self._owner_type(c),
            ) {
                return
            }
        }

        for var i: usize = 0; i < uses->ops.size(); ++i {
            var *o     = uses->ops[i]
            var called = _op_use(o)
            var dep = if (isa<BinaryOperatorExpr>(o)) => (cast<BinaryOperatorExpr>(
                          o,
                      )->op_dep_args)
                      else => create_empty_frozen_list<*Type>()
            if dep.size() == 0 && !decl_is_requirement(called.callee) {
                self._use_on(
                    called.inst,
                    self._op_receiver(o),
                    o->range,
                    d,
                    from,
                )

                continue
            }

            if !self._reach_dependent(
                from,
                d,
                called.callee,
                called.inst,
                dep,
                o->range,
                self._op_receiver(o),
            ) {
                return
            }
        }

        // `Box<T>::make<f64>`, whose record only `d` binds
        for var i: usize = 0; i < uses->fn_values.size(); ++i {
            var *v = uses->fn_values[i]
            self._use_on(
                self._fn_value_instance(v),
                self._value_receiver(v),
                v->range,
                d,
                from,
            )
        }

        // an instance keeps the place it's first taken at (mark_live runs
        // once), so placed uses go first: `var a = A<M>()` collects the
        // local's inferred type with no range before the `A<M>()` that
        // names it, and the hop note must land on that expression. A type
        // only rangeless uses name falls back to the root's use.
        for var pass: u32 = 0; pass < 2; ++pass {
            for var i: usize = 0; i < uses->types.size(); ++i {
                var site   = uses->type_at[i]
                var placed = site.start.is_valid()
                if placed != (pass == 0) {
                    continue
                }

                var *s? = d->substitute(self._canon(uses->types[i]))
                if s == &null || s->is_dependent() {
                    continue
                }

                if !placed {
                    site = from->use_at
                }

                if !self._take_type(from, s, site, 0) {
                    return
                }
            }
        }
    }

    /// Comparison `b` of eval fn instance `e`, through a bound: the operator
    /// that runs is the one the operand's type meets the bound with at `e`'s
    /// arguments (`d`), and an eval context takes it only when it is eval, a
    /// C++ constexpr one or a builtin's (TypeUtil::compares_in_eval). SC189E
    /// at the instance's use; EvalUsageChecking reports every other operator
    /// where it is written. A generic extension's eval operator compares
    /// through its own bounds (`Wrap<T>`'s through T's), read at the row's
    /// arguments: no call names an instance of it.
    priv fn _check_eval_op(self,
                           e:     *InstanceEntry,
                           d:     *Deduction,
                           b:     *BinaryOperatorExpr,
                           depth: u32 = 0) {
        if is_null_addr(b->lhs) || depth > 32 {
            return
        }

        var *x? = canon_unqual(d->substitute(self._object(b->lhs->type_)))
        if x == &null || x->is_dependent() || x->is_instantiation_dependent() {
            return
        }

        var rows: [*ConformanceRow]
        self.sc->instances->rows_of(x, &rows)
        for var i: usize = 0; i < rows.size(); ++i {
            var *row = rows[i]
            for var k: usize = 0; row->ok && k < row->reqs.size() && k < row->witnesses.size(); ++k {
                if self._entity(row->reqs[k]) != self._entity(b->resolved_op) {
                    continue
                }

                var *w? = dyn_cast_if_present<Declarations::FunctionDecl>(
                    row->witnesses[k],
                )

                if w == &null {
                    return
                }

                var ok = if (decl_is_requirement(w)) => (self.tu.compares_in_eval(
                             x,
                         ))
                         else => w->is_eval() || w->ffi_constexpr
                if !ok {
                    self.op_not_eval(b->range, w, e)
                    return
                }

                var ea: [*Type]
                row->ext_args_of(k, &ea)
                if ea.size() > 0 {
                    var uses = _NestedUses()
                    uses.dispatch_decl(w)
                    var dw = Deduction(self.sc, &null)
                    dw.bind_instance_args(w, ea, false)
                    for var j: usize = 0; j < uses.bound_cmps.size(); ++j {
                        self._check_eval_op(
                            e,
                            &dw,
                            uses.bound_cmps[j],
                            depth + 1,
                        )
                    }
                }

                return
            }
        }
    }

    /// SC189E: operator `f`, used at `at` in an eval context, is not eval.
    /// With `e`, the use is in the body of that instance, whose arguments
    /// chose `f`: reported where the instance is used, with its chain.
    pub fn op_not_eval(self,
                       at: SourceRange,
                       f:  *Declarations::FunctionDecl,
                       e:  *InstanceEntry? = null) {
        var use = if (e != &null) => (unwrap!(e)->use_at) else => at
        var b = self.sc->diag->report(
            DiagID::SC189E,
            use.start,
            "an eval context can use only 'eval' operators; this one is not 'eval'",
        )

        if e != &null {
            var in_ = self.inst_name(unwrap!(e))
            b.first(use, f"'{in_}' is instantiated here")
            b.note(at.start, f"'{in_}' uses the operator here")->child_first(at)
        } else {
            b.first(use)
        }

        b.note(
            DiagCode(DiagID::SC189N),
            f->range.start,
            "the operator is declared here",
        )->child_first(f->range)

        // A requirement stands for a C++ record's own operator in an
        // instance: no `eval` to add there.
        if !self.tu.is_foreign(f) && (e == &null || !decl_is_requirement(f)) {
            b.insert(f->range.start, "eval ", "make it 'eval'")
        }

        if e != &null {
            self.chain_notes(&b, unwrap!(e))
        }

        b.emit()
    }

    /// One dependent use in `e`'s body: the instance of `callee` its
    /// arguments `dep` name once `d` binds the body's parameters, reached
    /// from `e` and made live (its bounds checked) at `at`, on a receiver of
    /// type `recv` when a member. An interface's requirement is the member the
    /// receiver's type meets it with, at `dep` or at the arguments of `inst`,
    /// the requirement's own instance. A use whose arguments stay dependent
    /// belongs to an inner generic, whose own instances reach it, or to a
    /// member template whose receiver is not bound here (_use_on). False when
    /// `e` is too deep to reach a new instance (reported): the walk of `e`
    /// stops there.
    priv fn _reach_dependent(self,
                             e:         *InstanceEntry,
                             d:         *Deduction,
                             callee:    *Decl?,
                             inst:      *InstanceEntry?,
                             const dep: FrozenList<*Type>,
                             at:        SourceRange,
                             recv:      *Type?) -> bool {
        if callee == &null {
            return true
        }

        var args: [*Type]
        for var k: usize = 0; k < dep.size(); ++k {
            var *s? = d->substitute(dep[k])
            if s == &null || s->is_dependent() || s->is_instantiation_dependent() {
                return true
            }

            // a constructor call is the value it builds, so that its two
            // spellings reach one instance
            var *c  = unwrap!(canon_unqual(s))
            var *b? = ValueSlot(self.sc).built(c)
            args.push(if (b != &null) => (unwrap!(b)) else => c)
        }

        var *to? = callee
        if decl_is_requirement(callee) {
            for var k: usize = 0; dep.size() == 0 && inst != &null && k < inst->args.size(); ++k {
                args.push(inst->args[k])
            }

            to = self._conforming_member(d, unwrap!(callee), recv, &args)
            if to == &null {
                return true
            }
        }

        var *rep? = NameLookup::representative(to)
        for var k: usize = 0; k < args.size(); ++k {
            if _value_too_big(args[k]) {
                if !self._asking {
                    self._too_deep_at(e, self._spell(rep, &args), at, true)
                }

                return false
            }
        }

        if !self._asking && e->depth >= self._depth_limit() {
            var *have? = self.sc->instances->find(rep, unsafe &args)
            if have == &null || have->depth == 0 {
                self._too_deep_at(e, self._spell(rep, &args), at)

                return false
            }
        }

        var *ne? = GenericArgs::instance(self.sc, rep, unsafe &args)

        if ne == &null {
            return true
        }

        if self._asking {
            self._ask(unwrap!(ne))
            return true
        }

        // the witness of the conformance calls a bound's member, and each unit
        // that has the witness compiles the member with it: no plan holds it
        if !decl_is_requirement(callee) {
            self.sc->instances->add_reach(self._into, ne, self._into_at)
        }

        // Its failure is reported at the root use, the hop notes saying
        // which body asked for it (chain_notes).
        if self.sc->instances->mark_live(ne, SourceRange::invalid(), e, at) {
            self._check_bounds(ne)
        }

        self._use_on(ne, recv, at, d, e)
        return true
    }

    /// The instance the call `s` in the body of `e` names once `d` binds
    /// `e`'s parameters, made live by nothing; null while an argument stays
    /// open.
    pub fn called_instance(self,
                           e: *InstanceEntry,
                           s: *SureSite,
                           d: *Deduction) -> *InstanceEntry? {
        self._asked.clear()
        self._asking = true
        self._reach_dependent(e, d, s->callee, &null, s->args, s->at, &null)
        self._asking = false
        return if (self._asked.size() > 0) => (self._asked[0]) else => &null
    }

    /// The member that a use of interface requirement `req` on a receiver of
    /// type `recv` runs where `d` binds the body's parameters, from the rows
    /// the bounds of the instance were met with. `args`, what the use gives the
    /// requirement's own parameters, gets the arguments of the generic
    /// extension the member is in before them. Null where no instance runs: a
    /// receiver still dependent, a type's own operation, an interface's
    /// default, a plain method of a record, which is judged with the record;
    /// and where two conformances (`Into<A>`, `Into<B>`) meet `req` with
    /// different members.
    priv fn _conforming_member(self,
                               d:           *Deduction,
                               req:         *Decl,
                               recv:        *Type?,
                               @inout args: [*Type]) -> *Decl? {
        var *x? = canon_unqual(d->substitute(self._receiver_object(recv)))
        if x == &null || x->is_dependent() || x->is_instantiation_dependent() {
            return &null
        }

        var *want?                   = self._entity(req)
        var out:   *Decl?            = null
        var ext:   [*Type]
        var rows:  [*ConformanceRow]
        self.sc->instances->rows_of(x, &rows)
        for var i: usize = 0; i < rows.size(); ++i {
            var *row = rows[i]
            if !row->ok || args.size() == 0 && row->ext_args.size() == 0 {
                continue
            }

            for var k: usize = 0; k < row->reqs.size() && k < row->witnesses.size(); ++k {
                var *w? = dyn_cast_if_present<Declarations::FunctionDecl>(
                    row->witnesses[k],
                )

                if w == &null
                    || decl_is_requirement(w)
                    || decl_is_imported(w)
                    || (w->generic_params.size() == 0) != (args.size() == 0)
                    || self._entity(row->reqs[k]) != want {
                    continue
                }

                var of: [*Type]
                row->ext_args_of(k, &of)
                if of.size() == 0 && args.size() == 0 {
                    continue
                }

                var same = out == &null || out == self._entity(w) && of.size() == ext.size()
                for var j: usize = 0; same && out != &null && j < of.size(); ++j {
                    same = canon_unqual(of[j]) == canon_unqual(ext[j])
                }

                if !same {
                    return &null
                }

                out = self._entity(w)
                ext = of
            }
        }

        if out == &null {
            return &null
        }

        for var k: usize = 0; k < args.size(); ++k {
            ext.push(args[k])
        }

        args = ext
        return out
    }

    /// Every record instance in substituted type `t`, as _check_type finds
    /// them, each linked as reached by `outer` and made live below it at
    /// `at`. False when the chain ran past the depth limit (reported).
    priv fn _take_type(self,
                       outer: *InstanceEntry?,
                       t:     *Type?,
                       at:    SourceRange,
                       depth: u32) -> bool {
        var *c? = self._canon(t)
        if c == &null || depth > 16 {
            return true
        }

        match c->kind {
            case TypeKind::PointerType {
                return self._take_type(
                    outer,
                    cast<PointerType>(c)->pointee,
                    at,
                    depth + 1,
                )
            } case TypeKind::CXXLValueRefType {
                return self._take_type(
                    outer,
                    cast<CXXLValueRefType>(c)->referee,
                    at,
                    depth + 1,
                )
            } case TypeKind::CXXRValueRefType {
                return self._take_type(
                    outer,
                    cast<CXXRValueRefType>(c)->referee,
                    at,
                    depth + 1,
                )
            } case TypeKind::NullableType {
                return self._take_type(
                    outer,
                    cast<NullableType>(c)->inner,
                    at,
                    depth + 1,
                )
            } case TypeKind::FixedArrayType {
                return self._take_type(
                    outer,
                    cast<FixedArrayType>(c)->element,
                    at,
                    depth + 1,
                )
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    if !self._take_type(outer, r->args[i], at, depth + 1) {
                        return false
                    }
                }

                if r->outer != &null && !self._take_type(outer, r->outer, at, depth + 1) {
                    return false
                }

                if r->decl == &null || !decl_is_instance(r->decl) {
                    return true
                }

                var *ne? = self.sc->instances->entry_of(unwrap!(r->decl))
                if ne == &null {
                    return true
                }

                if self._asking {
                    self._ask(unwrap!(ne))
                    return true
                }

                self.sc->instances->add_reach(self._into, ne, self._into_at)
                if ne->depth > 0 {
                    return true
                }

                var big = _value_too_big(c)
                if big || unwrap!(outer)->depth >= self._depth_limit() {
                    self._too_deep_at(unwrap!(outer), self.tu.str(c), at, big)
                    return false
                }

                if self.sc->instances->mark_live(
                    ne,
                    SourceRange::invalid(),
                    outer,
                    at,
                ) {
                    self._check_bounds(ne)
                }

                return true
            } default {
                return true
            }
        }
    }

    priv fn _depth_limit(self) -> u32 {
        var lim = self.sc->opts.max_generic_depth
        if lim < 1 {
            lim = 1
        }

        return lim as u32
    }

    /// Live `e`, at the depth limit, needs `next` at `at` in its body: the
    /// chain is too long (D4). One error per root, at the root's use, naming
    /// the chain's first three and last three instances. `big`: a value
    /// argument of the next one is too big instead.
    priv fn _too_deep_at(self,
                         e:          *InstanceEntry,
                         const next: string,
                         at:         SourceRange,
                         big:        bool = false) {
        var chain: [*InstanceEntry]
        var r:     *InstanceEntry?  = e
        while r != &null {
            chain.push(r)
            r = r->via
        }

        var *root = chain[chain.size() - 1]
        for var i: usize = 0; i < self._too_deep.size(); ++i {
            if self._too_deep[i] == root {
                return
            }
        }

        self._too_deep.push(root)
        var names: [string]
        for var i: usize = chain.size(); i > 0; --i {
            names.push(_shortened(self.inst_name(chain[i - 1])))
        }

        names.push(_shortened(next))
        var n     = names.size()
        var shown = ""
        for var i: usize = 0; i < n; ++i {
            if n > 6 && i >= 3 && i + 3 < n {
                if i == 3 {
                    shown += " -> ..."
                }

                continue
            }

            if i > 0 {
                shown += " -> "
            }

            shown += "'" + names[i] + "'"
        }

        var lim = self._depth_limit()
        var b = self.sc->diag->report(
            DiagID::SC160E,
            e->use_at.start,
            if (big) => (f"a generic value argument grows past {VALUE_PARTS_MAX} operations: {shown}")
            else => f"instantiation depth exceeds {lim}: {shown}",
        )

        b.first(e->use_at, "the chain starts here")
        if at.start.is_valid() {
            b.note(
                at.start,
                f"'{names[n - 1]}' is required here, instantiation {if (big) => (n as u32) else => lim + 1} of the chain",
            )->child_first(at)
        }

        if !big {
            b.note("the limit is set by --cmax-generic-depth")
        }

        b.emit()
    }

    /// The instantiation chain of reached instance `e`, on `b`, an error
    /// reported at its root's use (Compiler/Spec/Generics.md#instance-diagnostics): one note per hop, innermost
    /// first, "in instantiation of 'X<A>' required here" at the use in the
    /// body that needed X<A>. Past N = --cmax-generic-backtrace hops
    /// (default 5: the first 3 and the last 2) the first ceil(N/2) and the
    /// last floor(N/2) are shown, with a note counting the rest. Each hop is one instance (the chain is the `via`
    /// links, acyclic), and an instance's failure is reported once, at the
    /// first use that needed it, so a second use of a failing instance adds
    /// nothing. Nothing for a root (`e` used directly). Public: a fact that
    /// fails for an instance (a lifecycle failure) reports at `use_at` with this.
    fn chain_notes(self, b: *DiagBuilder, e: *InstanceEntry) {
        var hops: [*InstanceEntry]
        var h:    *InstanceEntry?  = e
        while h != &null && h->via != &null {
            hops.push(h)
            h = h->via
        }

        var n = hops.size()
        if n == 0 {
            return
        }

        var cap = n
        if self.sc->opts.max_generic_backtrace > 0 {
            cap = (self.sc->opts.max_generic_backtrace as usize)
        }

        var head        = n
        var tail: usize = 0
        if n > cap {
            head = (cap + 1) / 2
            tail = cap / 2
        }

        for var i: usize = 0; i < n; ++i {
            if i >= head && i + tail < n {
                if i == head {
                    var more = n - head - tail
                    b->note(
                        f"{more} more instantiations in the chain; --cmax-generic-backtrace=0 shows them all",
                    )
                }

                continue
            }

            var *hp = hops[i]
            if !hp->via_at.start.is_valid() {
                continue
            }

            b->note(
                hp->via_at.start,
                f"in instantiation of '{self.inst_name(hp)}' required here",
            )->child_first(hp->via_at)
        }
    }

    /// `e` as the user reads it: `Wrap<Metric>`, `inner<Wrap<Metric>>`.
    pub fn inst_name(self, e: *InstanceEntry) -> string {
        if e->decl != &null && !isa_and_present<Declarations::FunctionDecl>(e->primary) {
            var *t? = self.sc->types->record(e->decl, unsafe &e->args)
            if t != &null {
                return self.tu.str(t)
            }
        }

        return self._spell(e->primary, &e->args)
    }

    priv fn _spell(self, prim: *Decl?, args: *[*Type]) -> string {
        var s = self.tu.decl_name(prim)
        s += "<"
        for var i: usize = 0; i < args->size(); ++i {
            if i > 0 {
                s += ", "
            }

            s += self.tu.str((*args)[i])
        }

        s += ">"
        return s
    }

    priv fn _fields_of(self, d: *Decl?) -> FrozenList<*Declarations::FieldDecl> {
        if isa_and_present<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(unwrap!(d))->fields
        }

        if isa_and_present<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(unwrap!(d))->fields
        }

        if isa_and_present<Declarations::UnionDecl>(d) {
            return cast<Declarations::UnionDecl>(unwrap!(d))->fields
        }

        return create_empty_frozen_list<*Declarations::FieldDecl>()
    }

    priv fn _methods_of(self, d: *Decl?) -> FrozenList<*Declarations::FunctionDecl> {
        if isa_and_present<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(unwrap!(d))->methods
        }

        if isa_and_present<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(unwrap!(d))->methods
        }

        if isa_and_present<Declarations::UnionDecl>(d) {
            return cast<Declarations::UnionDecl>(unwrap!(d))->methods
        }

        return create_empty_frozen_list<*Declarations::FunctionDecl>()
    }

    /// `row` and the rows of its interface's `derives` closure, each once:
    /// a call bound to a base's requirement goes through the BASE's witness
    /// (Compiler/Spec/Witnesses.md#interfaces-case-by-case), so the instance needs that row too, and a base
    /// requirement `x` does not meet is the bound's failure, reported at
    /// `at` like the bound's own. False when one was reported.
    priv fn _push_closure(self,
                          row:        *ConformanceRow,
                          x:          *Type,
                          @inout out: [*ConformanceRow],
                          at:         SourceRange,
                          b:          *ConstraintExpr) -> bool {
        for var i: usize = 0; i < out.size(); ++i {
            if (out)[i] == row {
                return true
            }
        }

        // One row covers the interface's whole composed requirement list,
        // inherited requirements included (InterfaceComposition): a call
        // through the bound goes through the bound's witness, so there are no
        // base rows to add.
        out.push(row)
        return true
    }

    /// ## the table

    /// THE row for (`x`, `iface`): the table's, else built by the
    /// requirement match below and recorded. Never null for an interface
    /// type; `ok` false when some requirement has no implementation on `x`.
    ///
    /// `declared` is the `impl` that declares it, for a GENERIC row (`x`
    /// over that decl's own parameters): the row is born with it, since
    /// codegen spells the partial specialization's head from it.
    ///
    /// Per TU (Compiler/Spec/Interfaces.md#program-wide-rows-per-tu-visibility): the table's row only where this TU can use it
    /// (_usable). Otherwise the match runs again over what this TU sees, and
    /// its result is DETACHED, never the table's: not ok with
    /// ConformanceRow::hidden naming the member this TU cannot see, or, when
    /// it found a different implementation this TU can see, not ok with
    /// `clash`: one conformance cannot have two (every TU's C++ carries
    /// the same witness). A row that is not ok is never recorded either: it
    /// was one TU's view (or one moment's: the extension index skips a TU
    /// whose types have not been resolved yet), not a fact of the program.
    ///
    /// Null for no interface, and for a conformance asked for inside its own
    /// question, which counts as met there (OpenConformances). A row that
    /// rests on an open question is held back, and one that is not ok is asked
    /// for once while any is open
    pub fn conforms(self, x: *Type?, iface: *Type?, declared: *Decl? = null) -> *ConformanceRow? {
        var *hit? = self.sc->instances->row_find(unwrap!(x), iface)
        if hit != &null && self._usable(hit) {
            return hit
        }

        var *idecl? = self._iface_decl(iface)
        if idecl == &null {
            return &null
        }

        var *q                      = &self.sc->open_rows
        var n                       = q->asked.size()
        var known: *ConformanceRow? = null
        if n > 0 && q->answer(unwrap!(x), unwrap!(iface), &known) {
            return known
        }

        if n > 0 && (q->endless || self._without_end(unwrap!(x), unwrap!(idecl))) {
            return &null
        }

        var m = q->mark()
        q->asked.push(unwrap!(x))
        q->asked.push(unwrap!(iface))
        var *row? = self._decide_row(x, iface, unwrap!(idecl), declared, hit)
        q->asked.truncate(n)
        if q->given != usize::MAX {
            q->hold(row)
            q->hand_on(n / 2, m)
        } else if row != &null && !row->ok {
            q->forget(m)
            q->unmet.push(unwrap!(row))
        } else if q->rests == usize::MAX {
            q->keep(m)
        } else {
            row = self._close_question(
                unwrap!(x),
                unwrap!(iface),
                declared,
                hit,
                row,
                n / 2,
                m,
            )
        }

        if n == 0 {
            q->endless = false
            q->unmet.clear()
            while q->bodies.size() > 0 {
                var *b = q->bodies[q->bodies.size() - 1]
                q->bodies.truncate(q->bodies.size() - 1)
                self._witness_body_rows(b)
            }
        }

        return row
    }

    /// How many instances of one declaration may ask for one interface inside
    /// each other: more than a type the backend takes can nest
    priv fn _question_limit(self) -> usize {
        return (self._depth_limit() as usize) * 2
    }

    /// Whether the open questions lead from one type to a larger one without
    /// end, now to `x` and `idecl` (`class <T> Grow { type Item =
    /// Kids<Grow<Kids<T>>> }`, where Kids<T> asks for the conformance of T):
    /// the declaration of `x` has asked for the interface as often as
    /// _question_limit allows. Reported once per file, at that declaration
    priv fn _without_end(self, x: *Type, idecl: *Declarations::InterfaceDecl) -> bool {
        var *q   = &self.sc->open_rows
        var lim  = self._question_limit()
        var *xd? = self.tu.record_decl(x)
        if q->asked.size() / 2 < lim || xd == &null {
            return false
        }

        var *pd           = unwrap!(self.tu.pattern_of(xd))
        var same: [usize]
        for var i: usize = 0; i < q->asked.size(); i += 2 {
            var *d?   = self.tu.record_decl(q->asked[i])
            var *own? = self._iface_decl(q->asked[i + 1])
            if d != &null && own == idecl && self.tu.pattern_of(d) == pd {
                same.push(i)
            }
        }

        if same.size() < lim {
            return false
        }

        q->endless = true
        if q->endless_told {
            return true
        }

        q->endless_told = true
        var one    = _shortened(self.tu.str(q->asked[same[0]]))
        var two    = _shortened(self.tu.str(q->asked[same[1]]))
        var is     = self.tu.str(q->asked[same[0] + 1])
        var lifted = self.sc->diag->lift_suppress()
        var b = self.sc->diag->report(
            DiagID::SC160E,
            pd->range.start,
            f"conformance depth exceeds {lim}: whether '{one}' implements '{is}' is decided by whether '{two}' does, and so on without end",
        )

        b.first(pd->range)
        b.note("the limit is twice --cmax-generic-depth")
        b.emit()
        self.sc->diag->restore_suppress(lifted)
        return true
    }

    /// The row (`x`, `iface`) gets where every question inside its own that
    /// leads back to it is answered with `given`, null for met. Nothing found
    /// on the way is kept. Null where it rests on an outer question
    priv fn _row_given(self,
                       x:        *Type,
                       iface:    *Type,
                       declared: *Decl?,
                       hit:      *ConformanceRow?,
                       given:    *ConformanceRow?) -> *ConformanceRow? {
        var *q = &self.sc->open_rows
        var m  = q->mark()
        var at = q->asked.size() / 2
        q->given    = at
        q->given_is = given
        q->asked.push(x)
        q->asked.push(iface)
        var *row? = self._decide_row(
            x,
            iface,
            unwrap!(self._iface_decl(iface)),
            declared,
            hit,
        )

        q->asked.truncate(at * 2)
        q->given = usize::MAX
        var outer = q->rests < at
        q->forget(m)
        return if (outer) => (&null) else => row
    }

    /// The row that (`x`, `iface`) has whether it is assumed to conform or
    /// not, when both times it does not: a clause that asks for the
    /// conformance and for its opposite (`T impl I && !(T impl I)`). Null
    /// where the assumption decides
    priv fn _unmet_either_way(self,
                              x:        *Type,
                              iface:    *Type,
                              declared: *Decl?,
                              hit:      *ConformanceRow?) -> *ConformanceRow? {
        var *met? = self._row_given(x, iface, declared, hit, &null)
        if met == &null || met->ok {
            return &null
        }

        var no = ConformanceRow()
        no.conformer  = x
        no.iface      = iface
        no.iface_decl = self._iface_decl(iface)
        no.ok         = false
        var *row? = self._row_given(
            x,
            iface,
            declared,
            hit,
            self.sc->instances->row_detached(&no),
        )

        return if (row == &null || row->ok) => (&null) else => row
    }

    /// Question `at`, (`x`, `iface`), asked at `m`, closed with yes, and that
    /// rests on it or on an outer one. `row` is held back while an outer one
    /// is open; otherwise it and every row that rests on it are facts, unless
    /// a test denies the question. Null for no row: two implementations that
    /// exist only where it is met. `declared` and `hit` are _decide_row's
    priv fn _close_question(self,
                            x:        *Type,
                            iface:    *Type,
                            declared: *Decl?,
                            hit:      *ConformanceRow?,
                            row:      *ConformanceRow?,
                            at:       usize,
                            const m:  OpenMark) -> *ConformanceRow? {
        var *q                    = &self.sc->open_rows
        var me: [*ConformanceRow]
        if row != &null {
            me.push(unwrap!(row))
        }

        // a row that asked for this one inside its question names it as any other
        var kept = m.links
        for var i = m.links; i < q->link_to.size(); ++i {
            var *from? = if (q->link_from[i] != &null) => (q->link_from[i]) else => row
            if q->link_to[i] < at {
                q->link_from[kept] = from
                q->link_to[kept]   = q->link_to[i]
                ++kept
            } else if from != &null && row != &null && from != row {
                self.sc->instances->row_add_bounds(unwrap!(from), &me)
            }
        }

        q->link_from.truncate(kept)
        q->link_to.truncate(kept)
        q->hold(row)
        if q->rests < at {
            q->hand_on(at, m)
            return row
        }

        var denied: [*Expr]
        for var i = m.tests; i < q->tests.size(); ++i {
            denied.push(q->tests[i])
        }

        var facts: [*ConformanceRow]
        for var i = m.held; i < q->held.size(); ++i {
            facts.push(q->held[i])
        }

        q->forget(m)
        if denied.size() > 0 {
            var *no? = self._unmet_either_way(x, iface, declared, hit)
            if no != &null {
                q->unmet.push(unwrap!(no))
                return no
            }
        }

        for var i: usize = 0; i < denied.size(); ++i {
            self._report_denied(denied[i], x, iface)
        }

        self.sc->instances->rows_add(&facts)
        for var i: usize = 0; i < facts.size(); ++i {
            self._witness_body_rows(facts[i])
        }

        return if (row != &null) => (facts[facts.size() - 1]) else => &null
    }

    /// `cond` holds only where `x` does not conform to `iface`, and `x`
    /// conforms only where `cond` holds: neither answer is right. Reported
    /// where it is found, also while a call is tried out: the row is a fact
    /// from here on, so nothing asks again
    priv fn _report_denied(self, cond: *Expr, x: *Type, iface: *Type) {
        var *q = &self.sc->open_rows
        if cond in q->told {
            return
        }

        q->told.push(cond)
        var lifted = self.sc->diag->lift_suppress()
        var xs     = self.tu.str(x)
        var is     = self.tu.str(iface)
        var b = self.sc->diag->report(
            DiagID::SC001E,
            cond->range.start,
            f"this test contradicts itself: '{xs}' would implement '{is}' only if it did not",
        )

        b.first(cond->range)
        var why = f"whether '{xs}' implements '{is}' is decided by this test, through an associated type, and each answer leads to the other one; ask for the conformance itself, or leave the test out of the clause"
        var *xd? = self.tu.record_decl(x)
        if xd != &null {
            b.note(xd->range.start, why)->child_first(xd->range)
        } else {
            b.note(why)
        }

        b.emit()
        self.sc->diag->restore_suppress(lifted)
    }

    /// Give the instance of each conformer in SemaContext::turned_away its
    /// refused row, so that every file that names the instance has the
    /// specialization that turns the concept false. Asked again: the first
    /// time may have been before every extension was indexed
    priv fn _carry_refused(self) {
        var *away = &self.sc->turned_away
        for var i: usize = 0; i < away->size(); i += 2 {
            var *x    = (*away)[i]
            var *row? = self.conforms(x, (*away)[i + 1])
            if row == &null || row->ok || !row->refused {
                continue
            }

            var rows: [*ConformanceRow]
            rows.push(unwrap!(row))
            self.sc->instances->add_rows(
                self.sc->instances->entry_of(self.tu.record_decl(x)),
                &rows,
            )
        }

        away->clear()
    }

    /// conforms for a pair whose table row, `hit`, this TU cannot use, or that
    /// has none
    priv fn _decide_row(self,
                        x:        *Type?,
                        iface:    *Type?,
                        idecl:    *Declarations::InterfaceDecl,
                        declared: *Decl?,
                        hit:      *ConformanceRow?) -> *ConformanceRow? {
        self._hidden = &null

        var row = ConformanceRow()
        row.conformer  = x
        row.iface      = iface
        row.iface_decl = idecl
        row.declared   = declared
        row.ok         = true
        // Parallel to the interface's composed requirement list. An
        // associated type's witness is the conformer's alias (or, for a
        // default, the requirement itself) and its type goes in
        // `assoc_types`; one the conformer does not supply fails the row.
        var decls: [*Decl]
        var srcs:  [*Type]
        self._reqs(idecl, iface, &decls, &srcs)
        // The row's lists view these locals (and decls, srcs) until
        // row_add / row_detached copies it; no local grows after its view.
        var ws:    [*Decl?]
        var ats:   [*Type?]
        var cnt:   [usize]
        var eas:   [*Type]
        var arows: [*ConformanceRow]
        var brows: [*ConformanceRow]
        var homes: [*Type] // parallel to ws: the type each witness was found on.
        var alt:   [*Decl?] // ws with each requirement's second implementation here.
        var two:   bool              = false
        var held                     = false // a member the concept would take was refused.
        var loose                    = false // a requirement the concept does not decide is unmet.
        for var i: usize = 0; i < decls.size(); ++i {
            var *m?          = dyn_cast<Declarations::FunctionDecl>(decls[i])
            var w:   *Decl?  = null
            var ea:  [*Type]
            var at:  *Type?  = null
            var *ta?         = dyn_cast<Declarations::TypeAliasDecl>(decls[i])
            if ta != &null {
                w = self._assoc_implementation(unwrap!(x), iface, ta, unsafe &at)
                // The supplied type must meet the associated type's own
                // bounds (`type Item impl Display`).
                if w != &null
                    && at != &null
                    && !self._assoc_bounds_met(
                        at,
                        ta,
                        unwrap!(x),
                        if (!is_null_addr(srcs[i])) => (srcs[i]) else => iface,
                        &arows,
                    ) {
                    w = &null
                }

                if w == &null {
                    row.ok = false
                }
            }

            var *wh?        = x
            var rv:  *Decl? = null
            if m != &null {
                var *k? = self._iface_decl(srcs[i])
                w   = self._implementation(x, srcs[i], k, m)
                wh  = self._found_on // the array's view when the view's member meets it.
                rv  = self._rival_beside(w)
                two = two || rv != &null
                if wh != x {
                    row.view = wh
                }

                // A `priv` / `prot` member meets a requirement only for an
                // `impl` declared in its own file (_witness_access_ok).
                if w != &null && !self._witness_access_ok(w, unwrap!(wh), idecl) {
                    if self._hidden == &null {
                        self._hidden = w
                    }

                    held = true
                    w    = &null
                }

                // A member whose `requires` clause is false for this
                // instance is dropped from it by C++ (Speller::member_requires):
                // `copy` on `[Mv]` meets no `Copyable`.
                var *mf? = dyn_cast_if_present<Declarations::FunctionDecl>(w)
                if mf != &null && self._dropped_from(mf, wh) {
                    w = &null
                }

                // An `@unavailable` member meets no requirement: a generic
                // body's call through the requirement would reach it unseen.
                if mf != &null && decl_is_unavailable(self.sc, mf) {
                    held = true
                    w    = &null
                }

                loose = loose
                    || w == &null && (m->generic_params.size() > 0 || decl_is_ctor_requirement(m))

                // A constructor slot's witness may be the record itself (its
                // implicit default constructor), which has no extension.
                var *wf? = dyn_cast_if_present<Declarations::FunctionDecl>(w)
                if w == &null || wf != &null && !self._ext_args(decl_extension_of(wf), unwrap!(wh), &ea) {
                    row.ok = false
                }
            }

            homes.push(unwrap!(wh))
            ws.push(w)
            alt.push(if (rv != &null) => (rv) else => w)
            ats.push(at)
            cnt.push(ea.size())
            for var k2: usize = 0; k2 < ea.size(); ++k2 {
                eas.push(ea[k2])
            }
        }

        row.witnesses     = self._view(&ws)
        row.reqs          = self._view(&decls)
        row.ext_args      = self._view(&eas)
        row.ext_arg_count = self._view(&cnt)
        row.sources       = self._view(&srcs)
        row.assoc_types   = self._view(&ats)
        row.assoc_rows    = self._view(&arows)
        row.hidden        = self._hidden
        // An implementation only another file sees is no refusal: the row is
        // that file's.
        row.refused = !row.ok && !two && hit == &null && (held || loose && self._hidden == &null)
        if !row.ok
            && !two
            && hit == &null
            && self._hidden == &null
            && !unwrap!(x)->is_dependent()
            && self._covering(unwrap!(x), iface, &row) != &null {
            row.refused = true
            self._turn_away(unwrap!(x), unwrap!(iface))
        }

        // Two implementations this TU sees: the row is not ok whichever the
        // table holds, and its clash is the row the other one makes.
        var *q   = &self.sc->open_rows
        var open = q->rests != usize::MAX
        if two && row.ok {
            // One of them may exist only where an open question is met
            var *clause? = if (open && q->given == usize::MAX) => (self._rival_clause(
                               &ws,
                               &alt,
                           ))
                           else => &null
            if clause != &null {
                q->deny(unwrap!(clause))
                return &null
            }

            row.ok        = false
            row.witnesses = self._view(&alt)
            var *other? = self.sc->instances->row_detached(&row)
            row.witnesses = self._view(&ws)
            row.clash     = other
            return self.sc->instances->row_detached(&row)
        }

        if hit != &null {
            if row.ok {
                row.ok    = false
                row.clash = hit
            }

            return self.sc->instances->row_detached(&row)
        }

        if !row.ok {
            return self.sc->instances->row_detached(&row)
        }

        row.covered_by = self._covering(unwrap!(x), iface, &row)
        if !unwrap!(x)->is_dependent() {
            for var i: usize = 0; i < row.witnesses.size(); ++i {
                var *wf? = dyn_cast_if_present<Declarations::FunctionDecl>(
                    row.witnesses[i],
                )

                if wf != &null {
                    self._extension_bound_rows(
                        decl_extension_of(wf),
                        homes[i],
                        unsafe &brows,
                        &null,
                    )
                }
            }

            // A tuple's element-wise witness calls each element's witness
            // of this interface, so their rows come with it.
            var elementwise = false
            if self.tu.is_tuple(x) {
                for var i: usize = 0; i < row.witnesses.size(); ++i {
                    elementwise = elementwise || self._is_tuple_slot(x, row.witnesses[i])
                }
            }

            if elementwise {
                var elems = self.tu.tuple_elems(self._canon(x))
                for var i: usize = 0; i < elems.size(); ++i {
                    var *er? = self.conforms(elems[i], iface)
                    if er != &null && unwrap!(er)->ok && !(unwrap!(er) in brows) {
                        brows.push(unwrap!(er))
                    }
                }
            }
        }

        row.bound_rows = self._view(&brows)
        row.seen_by.push(self.sc->ctx->fid)
        if q->rests != usize::MAX || q->given != usize::MAX {
            return self.sc->instances->row_detached(&row)
        }

        var *out? = self.sc->instances->row_add(&row)
        self._witness_body_rows(out)
        return out
    }

    /// The clause of the extension that gives the second implementation in
    /// `alt` where it differs from `ws`, or of the one that gives the first
    priv fn _rival_clause(self, ws: *[*Decl?], alt: *[*Decl?]) -> *Expr? {
        for var i: usize = 0; i < ws->size(); ++i {
            if (*ws)[i] == (*alt)[i] {
                continue
            }

            var *b? = decl_extension_of((*alt)[i])
            var *a? = decl_extension_of((*ws)[i])
            if b != &null && decl_requires_clause(b) != &null {
                return decl_requires_clause(b)
            }

            return if (a != &null) => (decl_requires_clause(a)) else => &null
        }

        return &null
    }

    /// Note (`x`, `iface`) for _carry_refused, once
    priv fn _turn_away(self, x: *Type, iface: *Type) {
        var *away = &self.sc->turned_away
        for var i: usize = 0; i < away->size(); i += 2 {
            if (*away)[i] == x && (*away)[i + 1] == iface {
                return
            }
        }

        away->push(x)
        away->push(iface)
    }

    /// The tuples concrete `row`'s witnesses compare in their bodies: a
    /// generic extension's member is reached through the row and no instance
    /// of it is made, so the Eq rows its body needs come with `row`: later,
    /// where one of them rests on an open question
    priv fn _witness_body_rows(self, row: *ConformanceRow?) {
        if row == &null || row->witnesses.size() == 0 {
            return
        }

        var *x? = row->conformer
        if x == &null || x->is_dependent() {
            return
        }

        var *q                      = &self.sc->open_rows
        var m                       = q->mark()
        var rows: [*ConformanceRow]
        for var k: usize = 0; k < row->witnesses.size(); ++k {
            var ea: [*Type]
            row->ext_args_of(k, &ea)
            if ea.size() == 0 || row->witnesses[k] == &null {
                continue
            }

            var uses = _NestedUses()
            uses.dispatch_decl(unwrap!(row->witnesses[k]))
            if uses.bound_cmps.size() == 0 && uses.choices.size() == 0 {
                continue
            }

            var d = Deduction(self.sc, &null)
            d.bind_instance_args(row->witnesses[k], ea, false)
            self._settle(&uses, &d)
            for var i: usize = 0; i < uses.bound_cmps.size(); ++i {
                var *t? = self._dependent_tuple(uses.bound_cmps[i], &d)
                if t == &null {
                    continue
                }

                var *r? = self.conforms(t, self.tu.eq_iface())
                if r != &null && r->ok && r != row {
                    rows.push(unwrap!(r))
                }
            }
        }

        if q->rests != usize::MAX {
            q->forget(m)
            q->bodies.push(unwrap!(row))
            return
        }

        q->keep(m)
        if rows.size() > 0 {
            self.sc->instances->row_add_bounds(unwrap!(row), &rows)
        }
    }

    /// The concrete tuple that comparison `b` of a generic body is on once
    /// `d` binds the body's parameters, or null: `b` compares no tuple they
    /// type, or one that stays dependent.
    priv fn _dependent_tuple(self, b: *BinaryOperatorExpr, d: *Deduction) -> *Type? {
        if is_null_addr(b->lhs) {
            return &null
        }

        var *t? = self._object(b->lhs->type_)
        if t == &null || !t->is_dependent() || !self.tu.is_tuple(t) {
            return &null
        }

        var *x? = canon_unqual(d->substitute(t))
        return if (self._is_tuple_slot(x, b->resolved_op)) => (x) else => &null
    }

    /// A view of `v`'s elements, valid while `v` lives and does not grow.
    priv fn <T> _view(self, v: *[T]) -> FrozenList<T> {
        var l = FrozenList<T>::empty()
        if v->size() > 0 {
            l.from_raw(unsafe (unwrap!(v->c_ptr_mutable()) as unsafe *T), v->size())
        }

        return l
    }

    /// ## visibility (the extension-visibility rule, per TU)

    /// The member _implementation skipped last because this TU cannot see
    /// it, though it matched: why a detached row is not ok.
    priv var _hidden: *Decl? = null
    /// report_miss's: the report is of the language's own question, asked at
    /// `_ask_at` in a generic body.
    priv var _lang_ask: bool        = false
    priv var _ask_why:  string      = ""
    priv var _ask_at:   SourceRange = SourceRange()
    /// The instance whose false value predicate the use being visited has
    /// reported (_check_member_requires_on), so its own check says nothing.
    priv var _quiet_for: *InstanceEntry? = null
    /// The type the witness _implementation returned last was found on: its
    /// conformer, or a fixed array's slice view (_array_view_home).
    priv var _found_on: *Type? = null
    /// The second implementation _meeting found beside its hit
    /// (_rival_for), or null.
    priv var _rival:     *Decl? = null
    priv var _rival_for: *Decl? = null
    /// The by-value parameter that alone kept the member _signature_matches
    /// refused last from meeting a `const` one: its type cannot be copied.
    priv var _lost_param: *Declarations::ParamDecl? = null
    /// Its type at the conformer.
    priv var _lost_type: *Type? = null
    // The extension-visible set (imports, and what they re-export) lives on
    // SemaContext (sees_extension_file): member and operator lookup filter
    // by the same set.

    /// Table row `row` is usable in this TU: each implementing decl that is
    /// an extension member is in this TU's extension-visible set (an own
    /// member is visible wherever its type is). Remembered on the row
    /// (seen_by), so a second ask is one lookup.
    priv fn _usable(self, row: *ConformanceRow) -> bool {
        var fid = self.sc->ctx->fid
        if self.sc->instances->row_visible_in(row, fid) {
            return true
        }

        for var i: usize = 0; i < row->witnesses.size(); ++i {
            var *w? = row->witnesses[i]
            if w != &null && !self._sees(w) {
                return false
            }
        }

        if self._sees_second(row) {
            return false
        }

        self.sc->instances->row_mark_visible(row, fid)
        return true
    }

    /// This TU sees a second implementation of a requirement `row` meets
    /// through an extension member: the table's row is then one of two
    /// here, whichever file recorded it first (SC163E at the use).
    priv fn _sees_second(self, row: *ConformanceRow) -> bool {
        var *hidden?   = self._hidden
        var *found_on? = self._found_on
        var two        = false
        for var i: usize = 0; !two && i < row->witnesses.size() && i < row->reqs.size(); ++i {
            var *m? = dyn_cast<Declarations::FunctionDecl>(row->reqs[i])
            if decl_extension_of(row->witnesses[i]) == &null
                || m == &null
                || decl_is_ctor_requirement(m)
                || i >= row->sources.size() {
                continue
            }

            var *src = row->sources[i]
            var *w? = self._implementation(
                row->conformer,
                src,
                self._iface_decl(src),
                m,
            )

            two = self._rival_beside(w) != &null
        }

        self._hidden   = hidden
        self._found_on = found_on
        return two
    }

    /// The second implementation _meeting found beside `w`, the witness
    /// _implementation just returned, or null.
    priv fn _rival_beside(self, w: *Decl?) -> *Decl? {
        if w == &null || self._rival_for != w {
            return &null
        }

        return self._rival
    }

    /// `d` may implement a requirement here: not an extension member, or
    /// one in a file this TU imports or gets re-exported (sees_extension_file).
    priv fn _sees(self, d: *Decl?) -> bool {
        if decl_extension_of(d) == &null {
            return true
        }

        var fid = self.tu.fid_of(d)
        if fid == self.sc->ctx->fid {
            return true
        }

        return extension_visible(self.sc, decl_extension_of(d), fid)
    }

    /// Whether `w`, the member found to implement a requirement of
    /// `idecl` on `x`, may: a `pub` one always; a `priv` or `prot` one
    /// only when `x`'s record declares `impl` of the interface (or one
    /// deriving it) in `w`'s own file, on the record or on an `extend`
    /// there. The witness that forwards to it is C++ code outside the
    /// record (`I_witness<X>::m`), which reaches a private member only as
    /// a friend, and a record befriends the witnesses of what its own file
    /// declares it implements (InterfaceEmitter::_friends). A structural
    /// conformance from anywhere else would be refused by C++, and inside
    /// a concept, silently: the concept turns false.
    priv fn _witness_access_ok(self,
                               w:     *Decl,
                               x:     *Type,
                               idecl: *Declarations::InterfaceDecl?) -> bool {
        var *f? = dyn_cast<Declarations::FunctionDecl>(w)
        if f == &null || f->is_implicit || idecl == &null {
            return true
        }

        var *vd? = visibility_decl(w)
        var v    = unwrap!(vd)->visibility

        // An unmarked member has the documented default visibility, not
        // `pub`: `priv` outside a module, `prot` in one
        // (VisibilityFacts::default_visibility_of). So a member meant to
        // satisfy an interface structurally is written `pub`, in its own
        // file as in any other.
        if v == VisibilityKind::None {
            v = default_visibility_of(vd)
        }

        if v != VisibilityKind::Private && v != VisibilityKind::Protected {
            return true
        }

        var *rd? = self.tu.record_decl(canon_unqual(x))
        if rd == &null {
            return true
        }

        var *rec? = NameLookup::representative(
            decl_pattern(NameLookup::representative(rd)),
        )

        var home = self.tu.fid_of(w)
        if self.tu.fid_of(rec) == home {
            var edges = decl_implements(rec)
            if self._impl_edges_name(&edges, idecl) {
                return true
            }
        }

        var *htu? = NameLookup::tu_of(w->semantic_dc)
        if htu == &null || htu->program == &null {
            return false
        }

        var *items = &unwrap!(htu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind != TopLevelKind::Decl {
                continue
            }

            if self._ext_declares(item.as_decl(), rec, idecl, 0) {
                return true
            }
        }

        return false
    }

    /// `d`, or a decl inside it (a module block, a visibility group), is
    /// an `extend` of `rec` that declares `impl` of `idecl`.
    priv fn _ext_declares(self,
                          d:     *Decl?,
                          rec:   *Decl?,
                          idecl: *Declarations::InterfaceDecl,
                          depth: u32) -> bool {
        if d == &null || depth > 32 {
            return false
        }

        if isa<Declarations::VisibilityGroupDecl>(d) {
            var *g = cast<Declarations::VisibilityGroupDecl>(d)
            for var i: usize = 0; i < g->members.size(); ++i {
                if self._ext_declares(g->members[i], rec, idecl, depth + 1) {
                    return true
                }
            }

            return false
        }

        if isa<Declarations::ModuleDecl>(d) {
            var *dc = cast<Declarations::ModuleDecl>(d)
            for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                if self._ext_declares(
                    *dc->dc_decls.get(i),
                    rec,
                    idecl,
                    depth + 1,
                ) {
                    return true
                }
            }

            return false
        }

        var *x? = dyn_cast<Declarations::ExtensionDecl>(d)
        if x == &null || x->target == &null || unwrap!(x->target)->canonical == &null {
            return false
        }

        var *td? = self.tu.record_decl(canon_unqual(unwrap!(x->target)->canonical))
        if td == &null {
            return false
        }

        if NameLookup::representative(
            decl_pattern(NameLookup::representative(td)),
        ) != rec {
            return false
        }

        return self._impl_edges_name(&x->implements, idecl)
    }

    /// An edge of `list` names `idecl` or an interface deriving it.
    priv fn _impl_edges_name(self,
                             list:  *FrozenList<Declarations::InheritEdge>,
                             idecl: *Declarations::InterfaceDecl) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var *e = list->get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            if self._iface_decl_derives(
                self._iface_decl(canon_unqual(e->base->canonical)),
                idecl,
                0,
            ) {
                return true
            }
        }

        return false
    }

    priv fn _iface_decl_derives(self,
                                have:  *Declarations::InterfaceDecl?,
                                want:  *Declarations::InterfaceDecl?,
                                depth: u32) -> bool {
        if have == &null || want == &null || depth > 32 {
            return false
        }

        if (have) == want {
            return true
        }

        for var i: usize = 0; i < have->derives_list.size(); ++i {
            var *e = have->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            if self._iface_decl_derives(
                self._iface_decl(canon_unqual(e->base->canonical)),
                want,
                depth + 1,
            ) {
                return true
            }
        }

        return false
    }

    /// The GENERIC declared row that covers concrete `row` of instance `x`:
    /// declared on x's pattern (`class <T> Box impl I`) or by a generic
    /// extension of it (`extend <E> Wrap<E> impl I`), its conformer and
    /// interface at x's arguments `x` and `iface`, and its witnesses
    /// `row`'s. Then its partial specialization is `row`'s witness, and a
    /// full one would only repeat it. Null otherwise: a non-instance, an
    /// explicit specialization's own members, a conformance only structural.
    ///
    /// A GENERIC `row` that its declaring decl only derives (`impl Hash`
    /// declares Eq too, _check_declared) is covered the same way by the decl
    /// that names `iface` itself: two partials over one conformer, each under
    /// its own bounds, are ambiguous to C++. One that is named stands.
    ///
    /// For a `row` that is not ok: the generic row whose witness C++ would
    /// take for `x` all the same (_stands)
    priv fn _covering(self, x: *Type, iface: *Type?, row: *ConformanceRow) -> *ConformanceRow? {
        if !isa<RecordType>(x) || iface == &null {
            return &null
        }

        var dep = x->is_dependent()
        if dep && (row->declared == &null || self._names_iface(
            unwrap!(row->declared),
            unwrap!(iface),
        )) {
            return &null
        }

        var *xd? = cast<RecordType>(x)->decl
        if xd == &null || (!dep && !decl_is_instance(xd)) {
            return &null
        }

        var *pat? = NameLookup::representative(self.sc->body_of(xd)) // a selected partial's `impl` list.
        if pat == &null {
            return &null
        }

        var edges = decl_implements(pat)
        for var i: usize = 0; i < edges.size(); ++i {
            var *g? = self._covers(
                pat,
                self._self_type(pat),
                edges.get(i)->base,
                x,
                iface,
                row,
            )

            if g != &null {
                return g
            }
        }

        var unsafe *exts = self.ml.extensions_of_decl(pat)
        if exts == &null {
            exts = self.ml.extensions_of_decl(self.tu.pattern_of(xd))
        }

        if exts == &null {
            return &null
        }

        for var i: usize = 0; i < exts->size(); ++i {
            var *e = (*exts)[i]
            if is_null_addr(e) || e->is_poisoned() || e->target == &null {
                continue
            }

            if decl_generic_params(e).size() == 0 {
                continue
            }

            for var k: usize = 0; k < e->implements.size(); ++k {
                var *g? = self._covers(
                    e,
                    self._canon(e->target),
                    e->implements.get(k)->base,
                    x,
                    iface,
                    row,
                )

                if g != &null {
                    return g
                }
            }
        }

        return &null
    }

    /// _covers for a `row` that is not ok: the generic row that `by`'s edge
    /// `bi` declares, for the interface itself or one that derives it, when
    /// its head admits `x`. The head carries `by`'s `impl` bounds and nothing
    /// else, so C++ does not see that `x` lacks a member of an extension
    /// whose clause is false for it, or that an associated type does not meet
    /// its bounds. It does see a member of the record itself dropped
    priv fn _stands(self,
                    by:    *Decl,
                    gx:    *Type,
                    bi:    *Type,
                    x:     *Type,
                    iface: *Type,
                    row:   *ConformanceRow) -> *ConformanceRow? {
        var *want? = self._iface_decl(iface)
        var *have? = self._iface_decl(bi)
        if !self._iface_decl_derives(have, want, 0) {
            return &null
        }

        var d = Deduction(self.sc, &null)
        if d.unify(gx, x, false) == ImplicitRank::None {
            return &null
        }

        // a deriving interface names `iface` over its own arguments: one of
        // its row's sources
        var *gi = bi
        if have != want {
            var *full? = self.conforms(gx, bi, by)
            if full == &null || !full->ok {
                return &null
            }

            for var i: usize = 0; i < full->sources.size(); ++i {
                var *s? = self._canon(full->sources[i])
                if s == &null || self._iface_decl(s) != want {
                    continue
                }

                var *si? = d.substitute(s)
                if si != &null && canon_unqual(si) == iface {
                    gi = unwrap!(s)
                    break
                }
            }
        }

        var *at? = d.substitute(gi)
        if at == &null || canon_unqual(at) != iface {
            return &null
        }

        if isa<Declarations::ExtensionDecl>(by)
            && self._extension_bound_rows(
                cast<Declarations::ExtensionDecl>(by),
                x,
                &null,
                &null,
            ) != &null {
            return &null
        }

        var *g? = self.conforms(gx, gi, by)
        if g == &null || !g->ok || g->witnesses.size() != row->witnesses.size() {
            return &null
        }

        for var i: usize = 0; i < g->witnesses.size(); ++i {
            if row->witnesses[i] == &null
                && (decl_extension_of(g->witnesses[i]) != &null
                    || isa_and_present<Declarations::TypeAliasDecl>(
                        row->reqs[i],
                    )) {
                return g
            }
        }

        return &null
    }

    /// _covering for one `impl` edge `base` of `by`, whose conformer is
    /// `gx`: its generic row when that covers `row`, else null.
    priv fn _covers(self,
                    by:    *Decl,
                    gx:    *Type?,
                    base:  *Type?,
                    x:     *Type,
                    iface: *Type?,
                    row:   *ConformanceRow) -> *ConformanceRow? {
        if gx == &null || base == &null || !gx->is_dependent() {
            return &null
        }

        var *bi? = self._canon(base)
        if bi == &null {
            return &null
        }

        // both sides *Decl?: == of a *D? and a *B? fails in the backend
        var idecl: *Decl? = self._iface_decl(bi)
        if !row->ok {
            return self._stands(by, unwrap!(gx), unwrap!(bi), x, unwrap!(iface), row)
        }

        if idecl != row->iface_decl {
            return &null
        }

        var d = Deduction(self.sc, &null)
        if d.unify(gx, x, false) == ImplicitRank::None {
            return &null
        }

        var *at? = d.substitute(bi)
        if at == &null || canon_unqual(at) != iface {
            return &null
        }

        // The table's generic row whoever can see it: coverage decides which
        // C++ specialization is THE witness, a program-wide fact (D7), not a
        // per-TU one.
        var *g? = self.sc->instances->row_find(gx, bi)
        if g == &null {
            g = self.conforms(gx, bi, by)
        }

        if g == &null || !g->ok || g->witnesses.size() != row->witnesses.size() {
            return &null
        }

        // Deduction reads no bound: over a generic row, `by` holds wherever
        // `row` does only when it is the record itself, or its own members
        // are the witnesses, which `row`'s bounds had to grant.
        var owner: *Decl? = by
        var all = !x->is_dependent() || !isa<Declarations::ExtensionDecl>(by)
        for var i: usize = 0; i < g->witnesses.size(); ++i {
            if self._entity(g->witnesses[i]) != self._entity(row->witnesses[i]) {
                return &null
            }

            var home: *Decl? = decl_extension_of(g->witnesses[i])
            if !all && home != owner {
                return &null
            }
        }

        return g
    }

    /// `d` as one entity across a pattern and its instances: a constructor
    /// slot's witness is the record, `Wrap` in a generic row and `Wrap<i32>`
    /// in a concrete one.
    priv fn _entity(self, d: *Decl?) -> *Decl? {
        if d == &null {
            return &null
        }

        return NameLookup::representative(self.tu.pattern_of(d))
    }

    /// `idecl`'s requirement decls and, for each, the interface instance it
    /// came through, at `iface`'s arguments. The composed list
    /// (InterfaceComposition); an interface it never composed (it was
    /// poisoned) contributes its own methods.
    priv fn _reqs(self,
                  idecl:        *Declarations::InterfaceDecl,
                  iface:        *Type?,
                  @inout decls: [*Decl],
                  @inout srcs:  [*Type]) {
        if idecl->compose_state != 2 {
            for var i: usize = 0; i < idecl->methods.size(); ++i {
                decls.push(idecl->methods[i])
                srcs.push(unwrap!(iface))
            }

            return
        }

        for var i: usize = 0; i < idecl->requirements.size(); ++i {
            var *r = idecl->requirements.get(i)
            decls.push(r->decl)
            srcs.push(unwrap!(self._through_iface(unwrap!(self._canon(r->source)), iface)))
        }
    }

    /// The arguments `x` binds the parameters of GENERIC extension `ext`
    /// to (`extend <E> Wrap<E>` reached through `Wrap<i32>`: [i32]),
    /// appended to `out`; nothing for a null `ext`. False when the target
    /// does not match `x` or leaves a parameter unbound.
    priv fn _ext_args(self,
                      ext:        *Declarations::ExtensionDecl?,
                      x:          *Type,
                      @inout out: [*Type]) -> bool {
        if ext == &null {
            return true
        }

        var eps = decl_generic_params(ext)
        if eps.size() == 0 {
            return true
        }

        var d = Deduction(self.sc, &null)
        // A GENERIC row's conformer is dependent (`Wrap<E>`), which
        // bind_from_extension declines; unified directly, the extension's
        // parameters bind to the row's own (E := E), which the partial
        // specialization then spells by name.
        var dep = x->is_dependent()
        if dep {
            if ext->target == &null || unwrap!(ext->target)->canonical == &null {
                return false
            }

            if d.unify(
                canon_unqual(unwrap!(ext->target)->canonical),
                canon_unqual(x),
                false,
            ) == ImplicitRank::None {
                return false
            }
        } else if !d.bind_extension_target(ext, x) {
            return false
        }

        for var i: usize = 0; i < eps.size(); ++i {
            var *gp = eps[i]
            if is_null_addr(gp) {
                return false
            }

            var *b? = d.lookup(NameLookup::representative(ext), gp->index)
            if b == &null {
                b = d.lookup(ext, gp->index)
            }

            if b == &null || b->is_dependent() && !dep {
                return false
            }

            out.push(b)
        }

        return true
    }

    /// The public `fn copy(const self) -> Self` that `x.copy()` calls on a
    /// value of record type `c`, or null: a member of the record, of its
    /// pattern (an instance's methods are its pattern's, whose return type
    /// names the pattern, `Vector<T>`), or of an extension of it whose
    /// bounds `c` meets (`extend <T impl Copyable> Vector<T>` for `[i32]`,
    /// not for `[Mv]`). A tuple has none.
    pub fn copy_method(self, c_in: *Type?) -> *Declarations::FunctionDecl? {
        var *c?    = canon_unqual(c_in)
        var *rd?   = self.tu.record_decl(c)
        var *imms? = self.sc->ctx->get_imm_table()
        if rd == &null || self.tu.is_tuple(c) || imms == &null {
            return &null
        }

        var *pd?           = self.tu.pattern_of(rd)
        var cands: [*Decl]
        self.ml.lookup(
            c,
            DeclName::ident(imms->intern_ident_copy("copy")),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *m? = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if m == &null
                || m->is_poisoned()
                || m->is_operator
                || (!m->is_method())
                || (!m->is_const())
                || m->params.size() != 1
                || m->return_type == &null
                || m->generic_params.size() != 0 {
                continue
            }

            if m->visibility == VisibilityKind::Private
                || m->visibility == VisibilityKind::Protected {
                continue
            }

            // The class spelled by its own name is a named type until
            // its canonical form is read.
            var *rt? = if (unwrap!(m->return_type)->canonical != &null) => (unwrap!(m->return_type)->canonical)
                             else => m->return_type
            var *rrd? = self.tu.record_decl(self.tu.as_value(rt))
            var self_typed = unwrap!(m->return_type)->kind == TypeKind::SelfType
                || rrd == rd
                || (rrd != &null && pd != &null && self.tu.pattern_of(rrd) == pd)
            if self_typed
                && self.unmet_extension_bound(m, c) == &null
                && !self.ext_value_false(m, c) {
                return m
            }
        }

        return &null
    }

    /// The first `impl` bound of the extension `f` is a member of that
    /// receiver `x` does not meet (`extend <T impl Copyable> Vector<T>`
    /// reached through a `[Mv]`), or null: `f` is no extension's member,
    /// the extension has no bound, every bound is met, or a bound is not
    /// decidable at `x` (a dependent argument; each instance checks it,
    /// _extension_rows).
    pub fn unmet_extension_bound(self,
                                 f: *Declarations::FunctionDecl,
                                 x: *Type?) -> *ConstraintExpr? {
        return self._extension_bound_rows(decl_extension_of(f), x, &null, &null)
    }

    /// unmet_extension_bound, with the argument that does not meet the
    /// bound and the bound's interface, both at `x`.
    pub fn unmet_extension_blocker(self, f: *Declarations::FunctionDecl, x: *Type?) -> ImplBlocker {
        var out = ImplBlocker{}
        out.bound = self._extension_bound_rows(
            decl_extension_of(f),
            x,
            &null,
            &out,
        )

        return out
    }

    /// unmet_extension_bound for any member of extension `ext`, appending
    /// the row of each bound met and those of the clause's value predicates
    /// (_pred_rows) to `out` when it is not null, and naming
    /// the unmet bound's argument and interface in `fail` when it is not
    /// null.
    priv fn _extension_bound_rows(self,
                                  ext:  *Declarations::ExtensionDecl?,
                                  x:    *Type?,
                                  out:  unsafe *[*ConformanceRow],
                                  fail: *ImplBlocker?) -> *ConstraintExpr? {
        if ext == &null || x == &null || x->is_dependent() {
            return &null
        }

        var xdd:    *Decl             = ext
        var bounds: [*ConstraintExpr]
        var vps:    [*Expr]
        self._impl_bounds(decl_requires_clause(xdd), &bounds)
        if out != &null {
            self._value_preds(decl_requires_clause(xdd), &vps)
        }

        if bounds.size() == 0 && vps.size() == 0 {
            return &null
        }

        var args: [*Type]
        if !self._ext_args(ext, x, &args) {
            return &null
        }

        var eps = decl_generic_params(xdd)
        var d   = Deduction(self.sc, &null)
        for var i: usize = 0; i < eps.size() && i < args.size(); ++i {
            if !is_null_addr(eps[i]) {
                d.bind(xdd, eps[i]->index, args[i])
            }
        }

        for var i: usize = 0; i < bounds.size(); ++i {
            var *b   = bounds[i]
            var *gp? = self._param_named(b, xdd)
            if gp == &null || gp->is_pack || is_null_addr(b->rhs) || b->rhs->canonical == &null {
                continue
            }

            var arg: *Type? = null
            for var j: usize = 0; j < eps.size() && j < args.size(); ++j {
                if eps[j] == gp {
                    arg = canon_unqual(args[j])
                }
            }

            var *iface? = canon_unqual(b->rhs->canonical)
            if unwrap!(iface)->is_dependent() {
                var *si? = d.substitute(iface)
                iface = if (si != &null) => (canon_unqual(si)) else => &null
            }

            if arg == &null || iface == &null || arg->is_dependent() || iface->is_dependent() {
                continue
            }

            var *row? = self.conforms(arg, iface)
            // asked for inside its own question: met (OpenConformances)
            if row == &null && self._iface_decl(iface) != &null {
                continue
            }

            if row == &null || !row->ok {
                if fail != &null {
                    fail->x     = arg
                    fail->iface = iface
                }

                return b
            }

            if out != &null && !(row in *out) {
                out->push(row)
            }
        }

        if out != &null {
            self._pred_rows(&vps, &d, &*out)
        }

        return &null
    }

    /// The member of `x` that implements requirement `m` of `iface`, or
    /// null. Every candidate member lookup finds is a decl the row could
    /// forward to; the one whose signature is `m`'s exactly wins.
    priv fn _implementation(self,
                            x:     *Type?,
                            iface: *Type,
                            idecl: *Declarations::InterfaceDecl?,
                            m:     *Declarations::FunctionDecl?) -> *Decl? {
        self._found_on  = x
        self._rival     = &null
        self._rival_for = &null
        if m == &null || m->is_poisoned() {
            return &null
        }

        if decl_is_ctor_requirement(m) {
            return self._ctor_implementation(x, iface, idecl, m)
        }

        var cands: [*Decl]
        self.ml.lookup(x, self._name_of(m), &cands)
        // A fixed array declares no members: a reading requirement it lacks
        // is met by its const slice view's member, as `a.m()` and `a == b`
        // reach it (Compiler/Spec/MemberLookup.md#fixed-array-members). So
        // `[T; N]` is Eq exactly where `[const T;]`'s `op ==` exists, i.e.
        // where T is. A `self` requirement would write through a const view.
        var *h? = x
        if cands.size() == 0 && m->is_method() && m->is_const() {
            h = self._array_view_home(x)
            if h != x {
                self.ml.lookup(h, self._name_of(m), &cands)
            }
        }

        var *own? = self._meeting(&cands, m, x, iface, idecl, h)
        if own != &null {
            return own
        }

        // The view's members of another shape are not the array's own: the
        // fallbacks below see an array that has none.
        if h != x {
            cands.clear()
        }

        // Member lookup does not return an extension this TU does not
        // import, so the skip above never sees it: ask for the hidden
        // extension's members directly, or the miss reads as a signature
        // mismatch instead of "import its module here".
        if self._hidden == &null {
            var hid: [*Decl]
            self.ml.hidden_extension_members(unwrap!(x), self._name_of(m), &hid)
            for var j: usize = 0; j < hid.size(); ++j {
                var *hf? = dyn_cast<Declarations::FunctionDecl>(hid[j])
                if hf == &null || hf->is_poisoned() {
                    continue
                }

                if self._signature_matches(hf, m, unwrap!(x), iface, idecl) {
                    self._hidden = NameLookup::representative(hf)

                    break
                }
            }
        }

        // The Copyable lang item's `copy` on a type with no Kairo member of
        // that name: a Kairo `copy` of another shape stays the type's own
        // (`x.copy()` binds to it), so it is not replaced here either. A C++
        // member is C++'s own operation (std::string::copy fills a buffer),
        // never Kairo's `copy`, so the copy constructor still stands in.
        if self._hidden == &null
            && !self._has_kairo_member(&cands, x)
            && self._is_copyable_slot(x, idecl, m) {
            return m
        }

        // A comparison the type does not declare is met by the operator a
        // use derives it from, as `a == b` reaches `op <=>`. Only with no
        // member of the requirement's name: a declared `op ==` of another
        // shape is a real mismatch, and one in a hidden extension keeps
        // its "import it" diagnostic.
        if cands.size() == 0 && self._hidden == &null {
            var *dw? = self._derived_implementation(x, iface, idecl, m)
            if dw != &null {
                return dw
            }
        }

        return self._native_implementation(x, iface, idecl, m)
    }

    /// The first of `cands` (members of `x` found on `h`) that implements
    /// requirement `m`: its signature, the bounds of its extension, and
    /// the extension's visibility here. `ret` replaces the requirement's
    /// result for a derived witness (_derived_implementation). Sets
    /// _found_on to `h` on a hit, and _hidden to the first match this TU
    /// cannot see (the extension-visibility rule), kept for the diagnostic.
    /// A hit records in _rival a second member of another extension that
    /// meets `m` here too (_rival_of).
    priv fn _meeting(self,
                     cands: *[*Decl],
                     m:     *Declarations::FunctionDecl,
                     x:     *Type?,
                     iface: *Type,
                     idecl: *Declarations::InterfaceDecl?,
                     h:     *Type?,
                     ret:   *Type? = null) -> *Decl? {
        for var i: usize = 0; i < cands->size(); ++i {
            var *f? = self._meets_here(
                cands,
                i,
                m,
                x,
                iface,
                idecl,
                h,
                ret,
                true,
            )

            if f == &null {
                continue
            }

            // computed before the stores: the scan's bound checks reach
            // conforms, which resets _rival
            var *r? = self._rival_of(cands, i, m, x, iface, idecl, h, ret)
            self._rival     = r
            self._rival_for = NameLookup::representative(f)
            self._found_on  = h
            return NameLookup::representative(f)
        }

        return &null
    }

    /// `cands[i]` as a member that implements `m` on `x` here (_meeting's
    /// tests), or null. `note_hidden`: record a match this TU cannot see
    /// in _hidden.
    priv fn _meets_here(self,
                        cands:       *[*Decl],
                        i:           usize,
                        m:           *Declarations::FunctionDecl,
                        x:           *Type?,
                        iface:       *Type,
                        idecl:       *Declarations::InterfaceDecl?,
                        h:           *Type?,
                        ret:         *Type?,
                        note_hidden: bool) -> *Declarations::FunctionDecl? {
        var *f? = dyn_cast<Declarations::FunctionDecl>((*cands)[i])
        if f == &null || f->is_poisoned() {
            return &null
        }

        if self._owned_by_interface(f) { // a bound's own requirement, never a witness.
            return &null
        }

        if !self._signature_matches(f, m, unwrap!(x), iface, idecl, h, ret) {
            return &null
        }

        // A member of an extension whose bounds `x` does not meet does
        // not exist for `x`: `extend <T impl I> Box<T> impl I` makes
        // `Box<A>` an `I` only where `A` is one. The same holds of a value
        // predicate of its clause.
        var *q     = &self.sc->open_rows
        var before = q->mark()
        if self.unmet_extension_bound(f, h) != &null || self.ext_value_false(f, h) {
            q->forget(before)
            return &null
        }

        // An extension this TU does not import implements nothing here
        // (the extension-visibility rule); kept for the diagnostic.
        if !self._sees(f) {
            q->forget(before)
            if note_hidden && self._hidden == &null {
                self._hidden = NameLookup::representative(f)
            }

            return &null
        }

        q->keep(before)
        return f
    }

    /// A member after `cands[i]` (the hit) that meets `m` here too and is
    /// another extension's, of the same genericity: one conformance with
    /// two implementations this TU sees, SC163E at the use (Compiler/Spec/
    /// Interfaces.md). A generic block beside a concrete one is left to
    /// overload rank, as at a direct call.
    priv fn _rival_of(self,
                      cands: *[*Decl],
                      i:     usize,
                      m:     *Declarations::FunctionDecl,
                      x:     *Type?,
                      iface: *Type,
                      idecl: *Declarations::InterfaceDecl?,
                      h:     *Type?,
                      ret:   *Type?) -> *Decl? {
        var *fe? = decl_extension_of((*cands)[i])
        if fe == &null {
            return &null
        }

        var generic = decl_generic_params(fe).size() > 0
        for var j: usize = i + 1; j < cands->size(); ++j {
            var *ge? = decl_extension_of((*cands)[j])
            if ge == &null
                || ge == fe
                || (decl_generic_params(ge).size() > 0) != generic
                || self._entity((*cands)[j]) == self._entity((*cands)[i]) {
                continue
            }

            var *g? = self._meets_here(
                cands,
                j,
                m,
                x,
                iface,
                idecl,
                h,
                ret,
                false,
            )

            if g != &null {
                return NameLookup::representative(g)
            }
        }

        return &null
    }

    /// The member that meets comparison requirement `m` through the
    /// operator a use of it is derived from (OperatorFacts::derived_source):
    /// `op ==` of Eq met by `op <=>`, `!=` by `op ==`. The source's operands
    /// are the requirement's and its result is `bool` for `op ==` and
    /// `Ordering` for `op <=>`; EmitWitness compares the call as the use
    /// does. Null for a requirement whose result is not `bool` (only a
    /// `bool` comparison is derived) or that declares a panic set (its
    /// panic result cannot be compared against 0).
    priv fn _derived_implementation(self,
                                    x:     *Type?,
                                    iface: *Type,
                                    idecl: *Declarations::InterfaceDecl?,
                                    m:     *Declarations::FunctionDecl) -> *Decl? {
        if !m->is_operator
            || !m->is_method()
            || m->op_token.size() != 1
            || m->generic_params.size() > 0
            || m->panic_result != &null {
            return &null
        }

        var *r? = self._canon(self._as_conformer(m->return_type, unwrap!(x), iface, idecl, m, m))
        if r == &null || !self.tu.is_builtin(r, BuiltinKind::Bool) {
            return &null
        }

        var *c? = self._canon(x)
        var cxx = false
        if c != &null {
            var *rd? = self.tu.record_decl(c)
            cxx = rd != &null && decl_is_imported(NameLookup::representative(rd))
        }

        var k = m->op_token[0].kind
        for var d: usize = 0; OperatorFacts::derived_source(k, d, cxx) != TokenKind::TkUnknown; ++d {
            var src    = OperatorFacts::derived_source(k, d, cxx)
            var *want? = r
            if src == TokenKind::OpLessEqualGreater {
                var a: [*Type]
                want = self.tu.lang_record(WellKnownType::Ordering, &a)
                if want == &null {
                    continue
                }
            }

            var cands: [*Decl]
            self.ml.lookup(x, DeclName::op_name(src), &cands)
            var *w? = self._meeting(&cands, m, x, iface, idecl, x, want)
            if w != &null {
                return w
            }
        }

        return &null
    }

    /// The type whose members fixed array `x` has: its const slice view
    /// `[const T;]` (an array declares none, and a requirement's receiver
    /// is read through the view without writing it), or `x` itself when it
    /// is not an array with a view. The const view also lets the witness
    /// build it over a `const` array operand.
    priv fn _array_view_home(self, x: *Type?) -> *Type? {
        if x == &null || self.tu.viewable_array(x) == &null {
            return x
        }

        var *v? = self.tu.array_view(self.sc->types->qualified(unwrap!(x), QUAL_CONST))
        return if (v != &null) => (v) else => x
    }

    /// An operator requirement met by an operator the conformer has with no
    /// decl to name: a builtin's own operator of the requirement's shape
    /// (`i32 + i32 -> i32` meets `fn op +(const self, o: Self) -> Self`,
    /// _builtin_op_result), or an imported C++ record's `==`, member or
    /// free, which C++ resolves (and checks) where the witness is
    /// instantiated. The requirement itself stands as the witness, as for a
    /// lifecycle slot on a builtin (_transfer_implementation); EmitWitness
    /// spells the specialization member as the builtin operation. An
    /// extension cannot declare these (`op +` on `i32` would take over every
    /// `i32 +` in the program), so without it no primitive could key a
    /// `{K: V}` (Lib/builtin/base/hash.k) or meet an arithmetic bound.
    /// Reached only when no member matched: a builtin or a pointer has none,
    /// and an imported record's own `operator==(const X&) const` is not the
    /// requirement's Kairo shape but is what C++ calls for `self == other`.
    /// A Kairo record never takes this path: its declared operator of
    /// another shape is a real mismatch.
    priv fn _native_implementation(self,
                                   x:     *Type?,
                                   iface: *Type,
                                   idecl: *Declarations::InterfaceDecl?,
                                   m:     *Declarations::FunctionDecl) -> *Decl? {
        if self._is_adt_slot(x, m) {
            return m
        }

        if self._is_tuple_slot(x, m) {
            return if (self._tuple_element_miss(x, iface) == usize::MAX) => (m) else => &null
        }

        if !m->is_operator && self._is_std_hash_slot(x, idecl, m) {
            return m
        }

        if !m->is_operator
            || !m->is_method()
            || m->op_token.size() != 1
            || m->generic_params.size() > 0 {
            return &null
        }

        // A compound assignment writes its receiver; every other operator
        // reads it.
        var k = m->op_token[0].kind
        if OperatorFacts::is_compound(k) == m->is_const() {
            return &null
        }

        var *c? = self._canon(x)
        if c == &null {
            return &null
        }

        var *want? = self._builtin_op_result(k, self._arity(m), c)
        if want == &null && k == TokenKind::OpEqualEqual && self._arity(m) == 1 {
            var *rd? = self.tu.record_decl(c)
            if rd != &null && decl_is_imported(NameLookup::representative(rd)) {
                want = self.tu.builtin(BuiltinKind::Bool)
            }
        }

        if want == &null {
            return &null
        }

        for var i: usize = 0; i < m->params.size(); ++i {
            var *mp = m->params[i]
            if is_null_addr(mp) || mp->is_self {
                continue
            }

            if self._as_conformer(mp->type_, unwrap!(x), iface, idecl, m, m) != c {
                return &null
            }
        }

        var *got? = self._canon(
            self._as_conformer(m->return_type, unwrap!(x), iface, idecl, m, m),
        )

        if self.tu.is_builtin(want, BuiltinKind::Void) {
            return if (got == &null || self.tu.is_builtin(got, BuiltinKind::Void)) => (m)
                   else => &null
        }

        return if (got != &null && got == self._canon(want)) => (m) else => &null
    }

    /// `m` on `x` is met by the variant held: `x` a concrete enum with
    /// payloads, `m` Eq's `op ==` or the Hash lang item's `hash`. Equality
    /// ignores payloads (enums.mdx), so the variant alone is compared and
    /// hashed (WitnessBodyLowering). An enum with a member of that name
    /// of its own (an `extend`) is met by it, or mismatches: not this.
    priv fn _is_adt_slot(self, x: *Type?, m: *Declarations::FunctionDecl) -> bool {
        var *c? = self._canon(x)
        if c == &null
            || unwrap!(c)->is_dependent()
            || payload_enum_of(c) == &null
            || !self.tu.is_tuple_requirement(m) {
            return false
        }

        var cands: [*Decl]
        self.ml.lookup(x, self._name_of(m), &cands)
        return cands.size() == 0
    }

    /// `m` on `x` is met element-wise: `x` a concrete tuple, `m` Eq's
    /// `op ==` or the Hash lang item's `hash` (TypeUtil::is_tuple_requirement).
    priv fn _is_tuple_slot(self, x: *Type?, m: *Decl?) -> bool {
        var *c? = self._canon(x)
        return c != &null
            && !unwrap!(c)->is_dependent()
            && self.tu.is_tuple(c)
            && self.tu.is_tuple_requirement(m)
    }

    /// The first element of tuple `x` that does not conform to `iface`, or
    /// usize::MAX when every one does: a tuple is Eq or Hash exactly where
    /// its elements are, and the requirement then stands as its own witness
    /// (EmitWitness spells the element-wise body). `conforms` resets the
    /// per-match state an outer `_implementation` is still reading, so it
    /// is put back.
    priv fn _tuple_element_miss(self, x: *Type?, iface: *Type?) -> usize {
        var *hidden?    = self._hidden
        var *found_on?  = self._found_on
        var *rival?     = self._rival
        var *rival_for? = self._rival_for
        var miss        = usize::MAX
        var elems       = self.tu.tuple_elems(self._canon(x))
        for var i: usize = 0; i < elems.size(); ++i {
            var *r? = self.conforms(elems[i], iface)
            // null: asked for inside its own question, so met
            if r != &null && !r->ok {
                miss = i
                break
            }
        }

        self._hidden    = hidden
        self._found_on  = found_on
        self._rival     = rival
        self._rival_for = rival_for
        return miss
    }

    /// The result of builtin operator `k` on `c` with `arity` operands
    /// besides the receiver, each a `c`, or null when `c` has no such
    /// operator built in: OperatorTyping's builtin rules, restricted to
    /// what the emitted C++ computes as Kairo does. `void` for a compound
    /// assignment, which a builtin has when its binary operator gives back
    /// `c`. Not granted: a float's `%`, a float's `<=>` outside the
    /// two-word library, `^^`, `byte` beyond `==`, `++`/`--`, and any
    /// operator but `==` on a float the library implements as a class
    /// (`f8e4m3`, `f8e5m2`, `f256`, `f512`), which has no C++ operator for
    /// the witness to call.
    priv fn _builtin_op_result(self, k: TokenKind, arity: usize, c: *Type) -> *Type? {
        var bk = OperatorFacts::compound_base(k)
        if bk != TokenKind::TkUnknown {
            if arity != 1 || self._builtin_op_result(bk, 1, c) != c {
                return &null
            }

            return self.tu.builtin(BuiltinKind::Void)
        }

        // `T?` compares through the library's Null, whose `==` needs the
        // payload's own built-in one. A payload that has only a Kairo `op ==`
        // has none for Null to call (a nullable of one is no `==` operand).
        var *inner? = self.tu.nullable_inner(c)
        if inner != &null {
            var cmp = k == TokenKind::OpEqualEqual
                || k == TokenKind::OpExclaimEqual
                || k == TokenKind::KwNotEq
            if cmp && arity == 1 && self._builtin_op_result(k, 1, unwrap!(inner)) != &null {
                return self.tu.builtin(BuiltinKind::Bool)
            }

            return &null
        }

        var kind  = self.tu.kind_of(c)
        var ptr   = kind == BuiltinKind::COUNT && self.tu.pointee(c) != &null
        var plain = plain_enum_of(c) != &null
        if kind == BuiltinKind::COUNT && !ptr && !plain {
            return &null
        }

        var soft = kind == BuiltinKind::F8E4M3
            || kind == BuiltinKind::F8E5M2
            || kind == BuiltinKind::F256
            || kind == BuiltinKind::F512
        var ints = self.tu.is_integer(c)
        var num  = self.tu.is_numeric(c) && !soft
        var chr  = kind == BuiltinKind::Char || is_c_character(kind)
        var flag = self.tu.is_bool(c)
        if arity == 0 {
            var neg = k == TokenKind::OpMinus
                && (self.tu.is_signed_int(c) || (self.tu.is_float(c) && !soft))
            var pos = k == TokenKind::OpPlus && num
            var inv = (k == TokenKind::OpTilde || k == TokenKind::KwCompl) && ints
            return if (neg || pos || inv) => (c) else => &null
        }

        if arity != 1 {
            return &null
        }

        if k == TokenKind::OpEqualEqual
            || k == TokenKind::OpExclaimEqual
            || k == TokenKind::KwNotEq {
            var eq = self.tu.is_numeric(c)
                || flag
                || chr
                || ptr
                || plain
                || kind == BuiltinKind::Byte
            return if (eq) => (self.tu.builtin(BuiltinKind::Bool)) else => &null
        }

        if k == TokenKind::OpLess
            || k == TokenKind::OpGreater
            || k == TokenKind::OpLessEqual
            || k == TokenKind::OpGreaterEqual {
            return if (num || chr || ptr) => (self.tu.builtin(BuiltinKind::Bool)) else => &null
        }

        if k == TokenKind::OpLessEqualGreater {
            // The two-word library's Ord covers the floats: its `<=>` on
            // an unordered pair (a NaN operand) answers Equal.
            var floats = self.sc->well_known->two_word() && self.tu.is_float(c) && !soft
            if !(ints || flag || floats || kind == BuiltinKind::Char) {
                return &null
            }

            var a: [*Type]
            return self.tu.lang_record(WellKnownType::Ordering, &a)
        }

        var arith = k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
        var bits = k == TokenKind::OpAmp
            || k == TokenKind::OpPipe
            || k == TokenKind::OpCaret
            || k == TokenKind::KwBitand
            || k == TokenKind::KwBitor
            || k == TokenKind::KwXor
        var on_int = OperatorFacts::integer_only(k)
        if (arith && num) || (bits && (ints || flag)) || (on_int && ints) {
            return c
        }

        return &null
    }

    /// The Hash lang item's `fn hash(const self) -> usize` on a pointer (its
    /// address), or on an imported C++ type with no `hash` member: met by
    /// `std::hash<X>`, which the
    /// witness calls (`::std::hash<X>{}(*self)`), so a C++ type usable as a
    /// `std::unordered_map` key keys a `{K: V}` with no Kairo code. Whether
    /// `std::hash<X>` is enabled is C++'s to check, at the witness.
    priv fn _is_std_hash_slot(self,
                              x:     *Type?,
                              idecl: *Declarations::InterfaceDecl?,
                              m:     *Declarations::FunctionDecl) -> bool {
        var *hd? = self.sc->well_known->get(WellKnownType::Hash)
        if hd == &null || NameLookup::representative(hd) != NameLookup::representative(idecl) {
            return false
        }

        // The two-word library's is `fn hash(const self, @inout h: Hasher)`:
        // the witness feeds the same value to `h`.
        var takes: usize = if (self.sc->well_known->two_word()) => (1 as usize) else => 0 as usize
        if !m->is_method()
            || !m->is_const()
            || self._arity(m) != takes
            || m->generic_params.size() > 0 {
            return false
        }

        if self.tu.decl_name(m) != "hash" {
            return false
        }

        // A pointer has no extension scope to carry a `hash` (Speller has no
        // scope name for `extend <T> *T`), so its address is its hash; a
        // plain enum has none to declare either, its value is.
        if self.tu.pointee(self._canon(x)) != &null {
            return true
        }

        var *rd? = self.tu.record_decl(self._canon(x))
        return rd != &null
            && (decl_is_imported(NameLookup::representative(rd))
                || plain_enum_of(self._canon(x)) != &null)
    }

    /// The Copyable lang item's `fn copy(const self) -> Self` on a COPY
    /// type: met by the copy constructor, which the witness runs
    /// (`return *self`), so every COPY type is duplicated through the one
    /// bound with no `copy` written. The requirement stands as the witness,
    /// as the Hash lang item's `hash` does on a pointer.
    priv fn _is_copyable_slot(self,
                              x:     *Type?,
                              idecl: *Declarations::InterfaceDecl?,
                              m:     *Declarations::FunctionDecl) -> bool {
        if !self._is_copy_requirement(idecl, m) {
            return false
        }

        var *c? = self._canon(x)
        return c != &null && self._is_copy_type(c)
    }

    /// Some of `cands` is a Kairo member (_is_cxx_member) that `x` has: one
    /// of a block whose value predicate is false for `x` does not exist.
    priv fn _has_kairo_member(self, cands: *[*Decl], x: *Type?) -> bool {
        for var i: usize = 0; i < cands->size(); ++i {
            if !self._is_cxx_member((*cands)[i])
                && !self.ext_value_false(
                    dyn_cast<Declarations::FunctionDecl>((*cands)[i]),
                    x,
                ) {
                return true
            }
        }

        return false
    }

    /// `d` is a member an imported C++ record declares; a Kairo `extend` of
    /// that record declares Kairo members.
    priv fn _is_cxx_member(self, d: *Decl) -> bool {
        return decl_is_imported(NameLookup::representative(d))
    }

    /// Requirement `m` of `idecl` is the Copyable lang item's `copy`.
    priv fn _is_copy_requirement(self,
                                 idecl: *Declarations::InterfaceDecl?,
                                 m:     *Declarations::FunctionDecl?) -> bool {
        if m == &null || idecl == &null || m->is_operator {
            return false
        }

        if !self._is_lang(idecl, WellKnownType::Copyable) {
            return false
        }

        return m->is_method()
            && m->is_const()
            && self._arity(m) == 0
            && m->generic_params.size() == 0
            && self.tu.decl_name(m) == "copy"
    }

    /// `c` is a COPY type a value of which can be made from another: its
    /// lifecycle category is Copy and its copy constructor is not dropped
    /// at this instance. An array is not one: it is no value, and is built
    /// from a list literal only.
    priv fn _is_copy_type(self, c: *Type) -> bool {
        if isa<FixedArrayType>(c) {
            return false
        }

        // An open category would silently mean "no" for a concrete type
        // (Asked too early, ClassLifecycle).
        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            c,
            "ConformanceChecking::_is_copy_type",
        )

        // A declared `@copy` whose `requires` fails at this instance is
        // dropped from it in C++ (`[Mv]`), and its one transfer constructor
        // was that copy: the instance is neither COPY nor MOVE.
        return f.category == LifecycleCategory::Copy && self.dropped_copy(c).ctor == &null
    }

    /// What supplies associated-type requirement `ta` of `iface` on
    /// `x`: `x`'s alias of that name, or `ta` itself when an explicit
    /// conformance takes its default; null when nothing does (structural
    /// conformance never takes a default). The type goes in `out`:
    /// Substitution::assoc_witness's answer, the same one every use reads.
    /// A dependent `x` (a generic row's `Wrap<E>`) reads its alias through
    /// E, which the partial specialization spells. A generic associated
    /// type (`type <K> Map`) is supplied by a generic alias of the same
    /// arity, and its type is that alias at its own parameters, which the
    /// witness spells as a member alias template.
    priv fn _assoc_implementation(self,
                                  x:     *Type,
                                  iface: *Type?,
                                  ta:    *Declarations::TypeAliasDecl,
                                  out:   unsafe *(*Type?)) -> *Decl? {
        var d   = Deduction(self.sc, &null)
        var *t? = d.assoc_witness(x, iface, ta)
        if t == &null || isa_and_present<AssocType>(canon_unqual(t)) {
            return &null
        }

        *out = t
        // The alias, when x declares one (a default has none): codegen
        // spells the type either way, the decl is for the report's note.
        var cands: [*Decl]
        var *imms?         = self.sc->ctx->get_imm_table()
        self.ml.lookup(
            x,
            DeclName::ident(unwrap!(imms)->intern_ident_copy(self.tu.decl_name(ta))),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *a? = dyn_cast<Declarations::TypeAliasDecl>(cands[i])
            if a != &null
                && !a->is_associated
                && a->generic_params.size() == ta->generic_params.size() {
                return NameLookup::representative(cands[i])
            }
        }

        return ta
    }

    /// `t`, supplied for associated type `ta` by conformer `x` through
    /// `iface`, meets every `impl` bound `ta` declares, read for `x` as
    /// every use reads them (Substitution::clause_bounds: `Self` is `x`,
    /// the interface's parameters its arguments, another associated type
    /// `x's`). A bound still dependent after that is not checked here, nor
    /// is a generic associated type's alias at its own parameters.
    priv fn _assoc_bounds_met(self,
                              t:           *Type,
                              ta:          *Declarations::TypeAliasDecl,
                              x:           *Type,
                              iface:       *Type?,
                              @inout rows: [*ConformanceRow]) -> bool {
        return self._unmet_assoc_bound(t, ta, x, iface, &rows) == &null
    }

    /// The row of the first bound of `ta` that `t` does not meet, or null
    /// when it meets every one (_assoc_bounds_met). SC161E reads its
    /// `hidden` to say why.
    priv fn _unmet_assoc_bound(self,
                               t:           *Type,
                               ta:          *Declarations::TypeAliasDecl,
                               x:           *Type,
                               iface:       *Type?,
                               @inout rows: [*ConformanceRow]) -> *ConformanceRow? {
        if t->is_dependent() && ta->generic_params.size() > 0 {
            return &null
        }

        var ready         = true
        var none: [*Type]
        var bs = Substitution(self.sc).clause_bounds(
            ta,
            x,
            iface,
            &none,
            &ready,
        )

        for var i: usize = 0; i < bs.size(); ++i {
            var *bt? = canon_unqual(bs[i])
            if unwrap!(bt)->is_dependent() {
                continue
            }

            var *r? = self.conforms(canon_unqual(t), bt)
            if r != &null && !r->ok {
                return r
            }

            // A generic row's dependent supply (`Item = Wrap<N>`) is no row of
            // its own: its instances' rows are, when they are formed.
            if r != &null && !t->is_dependent() {
                rows.push(r)
            }
        }

        return &null
    }

    /// The constructor of `x` that meets constructor requirement `m`, or
    /// null. Looked up as CallTyping's `_ctor_call` looks up `X(args)`: X's
    /// OWN table under DeclName::ctor(), never member lookup, whose walk
    /// reaches a base's constructors and no extension can add one. A record
    /// that declares none has the implicit default constructor `X()` types
    /// against, when there is something to build (Substitution::why_no_default);
    /// the record itself stands for it, so the row is complete. A builtin has
    /// no constructor to call (`i32()` is SC037E), and so meets none.
    priv fn _ctor_implementation(self,
                                 x:     *Type?,
                                 iface: *Type,
                                 idecl: *Declarations::InterfaceDecl?,
                                 m:     *Declarations::FunctionDecl) -> *Decl? {
        var *c? = self._canon(x)
        if c == &null {
            return &null
        }

        if m->transfer != Declarations::TransferKind::NotTransfer {
            return self._transfer_implementation(c, m)
        }

        if !isa<RecordType>(c) {
            return &null
        }

        var *d? = self.tu.record_decl(c)
        if d == &null || isa<Declarations::InterfaceDecl>(d) {
            return &null
        }

        var *dc?            = NameLookup::context_of(self.sc->body_of(d)) // an unfilled instance has an empty table; its body's.
        var cands: [*Decl?]
        if dc != &null {
            var cell = self.sc->lookup.in_context(dc, DeclName::ctor())
            if cell.found() {
                for var i: usize = 0; i < unwrap!(cell.cell)->size(); ++i {
                    cands.push(unwrap!(cell.cell)->get(i))
                }
            }
        }

        if cands.size() == 0 {
            if self._arity(m) == 0 && Substitution(self.sc).why_no_default(c).is_empty() {
                return NameLookup::representative(d)
            }

            return &null
        }

        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() || f->adt_role != Declarations::AdtRole::None {
                continue
            }

            if self._ctor_matches(f, m, c, iface, idecl) {
                return NameLookup::representative(f)
            }
        }

        return &null
    }

    /// A LIFECYCLE requirement (`@copy fn Copy(self, const other: Self)`)
    /// asks for a category, not a declared constructor (Doc: Interface
    /// Requirements): `@copy` is met by COPY types, `@move` by COPY and
    /// MOVE, NON_TRANSFER by neither: an implicit transfer counts, and a
    /// builtin is COPY. The record stands as the witness; a builtin has no
    /// decl, so the requirement itself does, which no consumer forwards to
    /// (a constructor slot never reaches a witness member).
    priv fn _transfer_implementation(self, c: *Type, m: *Declarations::FunctionDecl) -> *Decl? {
        // An open category would silently mean "no witness" for a concrete
        // type (Asked too early, ClassLifecycle).
        var f = lifecycle_of(self.sc)->facts_of_type_concrete(
            c,
            "ConformanceChecking::_transfer_implementation",
        )

        var ok = f.category == LifecycleCategory::Copy
        if m->transfer == Declarations::TransferKind::Move {
            ok = ok || f.category == LifecycleCategory::Move
        }

        // A declared `@copy` whose `requires` fails at this instance is
        // dropped from it in C++ (`[Mv]`), and its one transfer constructor
        // was that copy: the instance is neither COPY nor MOVE
        // (_is_copy_type reads the same two facts).
        if ok && f.category == LifecycleCategory::Copy && self.dropped_copy(c).ctor != &null {
            ok = false
        }

        if !ok {
            return &null
        }

        var *d? = self.tu.record_decl(c)
        if d != &null {
            return NameLookup::representative(d)
        }

        return m
    }

    /// _signature_matches for a constructor: no receiver constness and no
    /// return type to compare, and a generic record's parameters in the
    /// candidate bound from `x`, as `Box<i32>(n)` binds them.
    priv fn _ctor_matches(self,
                          f:     *Declarations::FunctionDecl,
                          m:     *Declarations::FunctionDecl,
                          x:     *Type,
                          iface: *Type,
                          idecl: *Declarations::InterfaceDecl?) -> bool {
        if f->generic_params.size() != m->generic_params.size() {
            return false
        }

        if f->params.size() != m->params.size() {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *fp = f->params[i]
            var *mp = m->params[i]
            if is_null_addr(fp) || is_null_addr(mp) {
                return false
            }

            if fp->is_self != mp->is_self {
                return false
            }

            if fp->is_self {
                continue
            }

            if fp->mode != mp->mode || fp->is_pack != mp->is_pack {
                return false
            }

            if self._as_ctor_param(fp->type_, f, x) != self._as_conformer(
                mp->type_,
                x,
                iface,
                idecl,
                m,
                f,
            ) {
                return false
            }
        }

        return true
    }

    /// Constructor `f`'s parameter type `t` as `X(args)` sees it: the
    /// record's parameters bound to `x`'s arguments, `f`'s own left as
    /// themselves. Top-level cv dropped.
    priv fn _as_ctor_param(self, t: *Type?, f: *Declarations::FunctionDecl, x: *Type) -> *Type? {
        var *c? = self._canon(t)
        if c == &null || !c->is_dependent() {
            return c
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(x)
        var *frep? = NameLookup::representative(f)

        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var *gp = f->generic_params[i]
            if is_null_addr(gp) {
                continue
            }

            d.bind(
                frep,
                gp->index,
                self.sc->types->generic_param(frep, gp->index, gp->is_pack),
            )
        }

        var *s? = d.substitute(c)
        return if (s != &null) => (canon_unqual(s)) else => c
    }

    /// Parameters after the receiver.
    priv fn _arity(self, m: *Declarations::FunctionDecl) -> usize {
        var n: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            if !is_null_addr(m->params[i]) && !m->params[i]->is_self {
                n += 1
            }
        }

        return n
    }

    priv fn _signature_matches(self,
                               f:     *Declarations::FunctionDecl,
                               m:     *Declarations::FunctionDecl,
                               x:     *Type,
                               iface: *Type,
                               idecl: *Declarations::InterfaceDecl?,
                               h:     *Type? = null,
                               ret:   *Type? = null) -> bool {
        // `ret`, when given, is the result `f` must have in place of `m`'s:
        // a derived witness returns its source operator's (`Ordering` for
        // `op <=>` meeting `op ==`).
        // `h` is the type `f` was found on: `x`, or the slice view of an
        // array `x` (_implementation). A view member's parameter that is the
        // view meets a requirement's `Self`: the array converts to it.
        var *fh = if (h != &null) => (unwrap!(h)) else => x
        if f->is_method() != m->is_method() {
            return false
        }

        if f->is_method() && f->is_const() != m->is_const() {
            return false
        }

        // `op l++` and `op r++` share a name and a parameter list; the
        // fixity is what makes them two members.
        if OperatorFacts::is_postfix(f) != OperatorFacts::is_postfix(m) {
            return false
        }

        // The convention is part of the signature: the witness is called as
        // the requirement says.
        if f->call_conv != m->call_conv {
            return false
        }

        if f->generic_params.size() != m->generic_params.size() {
            return false
        }

        if f->params.size() != m->params.size() {
            return false
        }

        var lost: *Declarations::ParamDecl? = null
        for var i: usize = 0; i < f->params.size(); ++i {
            var *fp = f->params[i]
            var *mp = m->params[i]
            if is_null_addr(fp) || is_null_addr(mp) {
                return false
            }

            if fp->is_self != mp->is_self {
                return false
            }

            if fp->is_self {
                continue
            }

            if fp->mode != mp->mode || fp->is_pack != mp->is_pack {
                return false
            }

            var *ct? = self._as_candidate(fp->type_, f, fh)
            var *mt? = self._as_conformer(mp->type_, x, iface, idecl, m, f)
            if ct != mt
                && !(fh != x
                     && ct != &null
                     && mt == self._canon(x)
                     && Conversion(self.sc).array_views_as(unwrap!(mt), ct)) {
                return false
            }

            // A call through the bound lends a `const` argument, which a
            // by-value parameter takes as a copy: nothing else can fill it.
            if mp->is_const
                && param_is_plain_value(fp)
                && ct != &null
                && !ct->is_dependent()
                && !isa<FixedArrayType>(ct)
                && !self._is_copy_type(ct) {
                lost            = fp
                self._lost_type = ct
            }
        }

        var *want? = if (ret != &null) => (self._canon(ret))
                     else => self._as_conformer(
                         m->return_type,
                         x,
                         iface,
                         idecl,
                         m,
                         f,
                     )

        if self._as_candidate(f->return_type, f, fh) != want {
            return false
        }

        if lost != &null {
            self._lost_param = lost
            return false
        }

        return true
    }

    /// Candidate `f`'s type `t` as reached through `x`: a generic
    /// extension's parameters bound from `x` (its target unified with it),
    /// `f`'s own parameters left as themselves. Top-level cv dropped.
    priv fn _as_candidate(self, t: *Type?, f: *Declarations::FunctionDecl, x: *Type) -> *Type? {
        var *c? = self._canon(t)
        if c == &null || !c->is_dependent() {
            return c
        }

        var d = Deduction(self.sc, &null)
        if !d.bind_from_extension(f, x) {
            return c
        }

        // A member of a generic record (`class <T> Holder { fn first() ->
        // T }`) reached through an instance reads T at its argument, as a
        // call on that instance does.
        if decl_extension_of(f) == &null && isa_and_present<RecordType>(canon_unqual(x)) {
            d.bind_from_record(canon_unqual(x))
        }

        var *frep? = NameLookup::representative(f)

        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var *gp = f->generic_params[i]
            if is_null_addr(gp) {
                continue
            }

            d.bind(
                frep,
                gp->index,
                self.sc->types->generic_param(frep, gp->index, gp->is_pack),
            )
        }

        var *s? = d.substitute(c)
        return if (s != &null) => (canon_unqual(s)) else => c
    }

    /// Requirement type `t` as conformer `x` sees it: the interface's own
    /// parameters bound to `iface`'s arguments, a GENERIC requirement's own
    /// parameters to candidate `f`'s by position (`fn <U> put(u: U)` and
    /// `fn <V> put(v: V)` are one signature), then `Self` replaced by `x`.
    /// Top-level cv dropped, as for any signature compare.
    priv fn _as_conformer(self,
                          t:     *Type?,
                          x:     *Type,
                          iface: *Type?,
                          idecl: *Declarations::InterfaceDecl?,
                          m:     *Declarations::FunctionDecl,
                          f:     *Declarations::FunctionDecl) -> *Type? {
        var *c? = self._canon(t)
        if c == &null {
            return &null
        }

        var d = Deduction(self.sc, &null)
        // Self first: in a GENERIC interface it is `I<T>` over I's own
        // parameters, which the substitution below would turn into an
        // instance (`I<i32>`) that does not read as Self.
        // A dependent x waits: the substitution cannot bind the caller's
        // parameters, and would give up on the whole type.
        if !x->is_dependent() {
            c = d.replace_self(c, idecl, x, true)
        }

        if unwrap!(c)->is_dependent() {
            d.bind_from_record(iface)
            var *mrep? = NameLookup::representative(m)

            var *frep? = NameLookup::representative(f)

            for var i: usize = 0; i < m->generic_params.size(); ++i {
                var *gp = m->generic_params[i]
                if is_null_addr(gp) {
                    continue
                }

                d.bind(
                    mrep,
                    gp->index,
                    self.sc->types->generic_param(
                        frep,
                        f->generic_params[i]->index,
                        gp->is_pack,
                    ),
                )
            }

            var *s? = d.substitute(c)
            if s != &null {
                c = s
            }
        }

        return canon_unqual(d.replace_self(c, idecl, x))
    }

    priv fn _canon(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        return canon_unqual(c)
    }

    /// The requirement's name in THIS TU's imm space: the interface may be
    /// another file's, and MemberLookup keys identifiers by the asking TU.
    /// An operator's name is its table key, which carries no fixity marker:
    /// `op l++` and `op r++` are one name, told apart by _signature_matches.
    priv fn _name_of(self, m: *Declarations::FunctionDecl) -> DeclName {
        if m->is_operator {
            return op_decl_name(m)
        }

        var *imms? = self.sc->ctx->get_imm_table()
        return DeclName::ident(
            unwrap!(imms)->intern_ident_copy(
                self.tu.decl_name(m),
            ),
        )
    }

    /// ## bounds

    /// Every `impl` conjunct of `e`, in clause order (RequiresDesugar hoisted
    /// the inline bounds in; ConstraintExtraction splits it the same way).
    priv fn _impl_bounds(self, e: *Expr?, out: *[*ConstraintExpr]) {
        var cs: [*ConstraintExpr]
        constraint_conjuncts(e, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if !cs[i]->is_derives() {
                out->push(cs[i])
            }
        }
    }

    /// The generic parameter of `owner` that conjunct `c` constrains, or
    /// null (a conjunct on an enclosing record's parameter).
    priv fn _param_named(self,
                         c:     *ConstraintExpr,
                         owner: *Decl?) -> *Declarations::GenericParamDecl? {
        var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
        if id == &null {
            return &null
        }

        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null {
            return &null
        }

        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i] == gp {
                return gp
            }
        }

        return &null
    }

    /// The associated type a bound of `owner` constrains (`S::Item impl
    /// I`) at instance `e`'s arguments; null for any other subject, or one
    /// still dependent.
    priv fn _assoc_bound_arg(self, c: *ConstraintExpr, owner: *Decl, e: *InstanceEntry) -> *Type? {
        if !isa_and_present<ChainExpr>(self.tu.strip_parens(c->lhs)) {
            return &null
        }

        var d   = Deduction(self.sc, &null)
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size() && i < e->args.size(); ++i {
            if !is_null_addr(gps[i]) {
                d.bind(owner, gps[i]->index, e->args[i])
            }
        }

        var *x? = self._bound_arg(c, &d)
        if x == &null || x->is_dependent() {
            return &null
        }

        return x
    }

    /// The bound's interface at instance `e`: `T impl Container<U>` with
    /// U bound to e's argument.
    priv fn _bound_iface(self, c: *ConstraintExpr, owner: *Decl, e: *InstanceEntry) -> *Type? {
        if is_null_addr(c->rhs) || c->rhs->canonical == &null {
            return &null
        }

        var *t? = canon_unqual(c->rhs->canonical)
        if !unwrap!(t)->is_dependent() {
            return t
        }

        var d   = Deduction(self.sc, &null)
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size() && i < e->args.size(); ++i {
            if is_null_addr(gps[i]) {
                continue
            }

            d.bind(owner, gps[i]->index, e->args[i])
        }

        var *s? = d.substitute(t)
        return if (s != &null) => (canon_unqual(s)) else => &null
    }

    /// Base interface `base`, written in a `derives` edge of `derived`'s
    /// declaration, at `derived`'s arguments.
    priv fn _through_iface(self, base: *Type, derived: *Type?) -> *Type? {
        if !base->is_dependent() {
            return base
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(derived)
        var *s? = d.substitute(base)
        return if (s != &null) => (canon_unqual(s)) else => base
    }

    priv fn _iface_decl(self, iface: *Type?) -> *Declarations::InterfaceDecl? {
        if iface == &null || !isa<RecordType>(iface) {
            return &null
        }

        var *d? = NameLookup::representative(
            self.tu.pattern_of(cast<RecordType>(iface)->decl),
        )

        return dyn_cast_if_present<Declarations::InterfaceDecl>(d)
    }

    priv fn _owned_by_interface(self, d: *Decl) -> bool {
        if d->semantic_dc == &null {
            return false
        }

        var *home? = (unwrap!(d->semantic_dc))->owner_decl()
        return home != &null && isa<Declarations::InterfaceDecl>(home)
    }

    /// ## where the language asks

    /// The row by which `x` conforms to `iface`, an interface the language
    /// itself asks `x` for (an f-string hole's `Repr`), or null. A type that
    /// has nothing of the interface's names does not mean it, and the place
    /// that asks goes on without it. One that has such a method, in another
    /// shape or hidden, does: `miss` is then the failed row, which
    /// report_miss reports. A bound and `T impl I` as a value ask `conforms`.
    pub fn asked(self, x: *Type, iface: *Type, miss: *(*ConformanceRow?)) -> *ConformanceRow? {
        self.ml.index_extensions()
        var *row? = self.conforms(x, iface)
        if row == &null || row->ok {
            return row
        }

        if row->clash != &null {
            *miss = row
            return &null
        }

        for var i: usize = 0; i < row->witnesses.size(); ++i {
            var *m? = dyn_cast<Declarations::FunctionDecl>(row->reqs[i])
            if row->witnesses[i] == &null
                && m != &null
                && self._named_member(x, unwrap!(m), TokenKind::TkUnknown, true) != &null {
                *miss = row
                break
            }
        }

        return &null
    }

    /// The requirement by which a bound of `t`, a bounds-checked parameter,
    /// grants the function of `iface`: a bound on `iface`, or on an interface
    /// that requires a function of its name and signature. Null when none does.
    pub fn granted(self, t: *Type, iface: *Type) -> *Decl? {
        var *idecl? = self._iface_decl(iface)
        if idecl == &null || idecl->methods.size() == 0 {
            return &null
        }

        var *m     = idecl->methods[0]
        var bounds = Substitution(self.sc).bound_ifaces(t)
        for var i: usize = 0; i < bounds.size(); ++i {
            var cands: [*Decl]
            self.ml.lookup(bounds[i], self._name_of(m), &cands)
            for var j: usize = 0; j < cands.size(); ++j {
                var *f? = dyn_cast<Declarations::FunctionDecl>(cands[j])
                if f != &null && self._signature_matches(unwrap!(f), m, t, iface, idecl) {
                    return cands[j]
                }
            }
        }

        return &null
    }

    /// SC162E at `at` for `row`, a miss `asked` gave. `e` is the instance the
    /// question was asked in, and `why` its note at `why_at`, the place in the
    /// generic body that asks.
    pub fn report_miss(self,
                       at:        SourceRange,
                       row:       *ConformanceRow,
                       e:         *InstanceEntry? = null,
                       const why: string          = "",
                       why_at:    SourceRange     = SourceRange()) {
        self._lang_ask = true
        self._ask_why  = why.copy()
        self._ask_at   = why_at
        self._report(at, &null, unwrap!(row->conformer), row->iface, row, e)
        self._lang_ask = false
    }

    /// What a miss of the language's own question adds to SC162E: where the
    /// generic body asks, and nothing for a bound's.
    priv fn _lang_ask_note(self, b: *DiagBuilder) {
        if self._lang_ask && self._ask_at.is_valid() {
            b->note(self._ask_at.start, self._ask_why.copy())->child_first(
                self._ask_at,
            )
        }
    }

    /// The method of `x` that has the name of `req`, the requirement the
    /// language asked for, noted with the edits that make it fit: `const` on
    /// its `self` and `pub`. Its parameters and result are the author's.
    priv fn _near_miss_note(self,
                            d:     *DiagBuilder,
                            x:     *Type,
                            iface: *Type?,
                            req:   *Declarations::FunctionDecl) {
        var *near? = self._named_member(x, req, TokenKind::TkUnknown, true)
        if near == &null {
            return
        }

        var *nf = cast<Declarations::FunctionDecl>(unwrap!(near))
        var rn  = self._req_name(req)
        self._note_other_shape(d, unwrap!(near), rn)
        if nf->is_method() && !nf->is_const() && req->is_const() {
            for var i: usize = 0; i < nf->params.size(); ++i {
                var *p = nf->params[i]
                if !is_null_addr(p) && p->is_self && p->name.range.start.is_valid() {
                    d->insert(
                        p->name.range.start,
                        "const ",
                        f"make '{rn}' take 'const self'",
                    )
                }
            }
        }

        if !self._witness_access_ok(unwrap!(near), x, self._iface_decl(iface)) {
            d->fix_make_pub(near->visibility_range(), near->range.start, rn)
        }
    }

    /// ## the diagnostic

    /// `scale`, or `op +=` for an operator: an operator's name token is its
    /// operator token, which decl_name cannot spell as an identifier.
    priv fn _req_name(self, m: *Declarations::FunctionDecl) -> string {
        if !m->is_operator {
            return self.tu.decl_name(m)
        }

        var *ctx? = NameLookup::ctx_of(m)
        var s     = "op "
        for var i: usize = 0; i < m->op_token.size(); ++i {
            s += unwrap!(ctx)->get_spelling(m->op_token[i])
        }

        return s
    }

    /// `Counter(i32, Counter)`: constructor requirement `m` as conformer
    /// `x` would declare it, Self and the interface's parameters replaced.
    priv fn _ctor_spelling(self,
                           m:     *Declarations::FunctionDecl,
                           x:     *Type,
                           iface: *Type?,
                           idecl: *Declarations::InterfaceDecl) -> string {
        var s        = self.tu.str(x) + "("
        var k: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if k > 0 {
                s += ", "
            }

            s += self.tu.str(
                self._as_conformer(p->type_, x, iface, idecl, m, m),
            )

            k += 1
        }

        return s + ")"
    }

    /// The note at `hr`, the private or protected member that would
    /// implement a requirement but may not, and the fix-it making it `pub`:
    /// where a visibility is written, and where the language itself asks.
    priv fn _hidden_member_notes(self, b: *DiagBuilder, hr: *Decl) {
        var *hf = cast<Declarations::FunctionDecl>(hr)
        var hn  = self._req_name(hf)
        var hat = if (hf->is_operator && hf->op_token.size() > 0) => (hf->op_token[0].range)
                  else => decl_name_tok(hr).range
        b->note(
            hat.start,
            f"'{hn}' is declared here: a private or protected member implements a requirement only for an 'impl' declared in its own file",
        )->child_first(hat)
        var written = hr->visibility_range()
        if written.is_valid() || self._lang_ask {
            b->fix_make_pub(written, hr->range.start, hn)
        }
    }

    /// `e`, when given, is the instance whose bound failed: a reached one
    /// gets its instantiation chain (chain_notes).
    priv fn _report(self,
                    at:    SourceRange,
                    b:     *ConstraintExpr?,
                    x:     *Type,
                    iface: *Type?,
                    row:   *ConformanceRow?,
                    e:     *InstanceEntry? = null) {
        // A bound that names no interface is SC166E where it is written,
        // which may be another file.
        if row == &null && iface != &null && self._iface_decl(iface) == &null {
            return
        }

        var xs                                    = self.tu.str(x)
        var is                                    = self.tu.str(iface)
        var missing                               = ""
        var req:    *Declarations::FunctionDecl?  = null
        var areq:   *Declarations::TypeAliasDecl? = null
        var asrc:   *Type?                        = null
        var rsrc:   *Type?                        = null
        if row != &null {
            var decls: [*Decl]
            var srcs:  [*Type]
            self._reqs(
                cast<Declarations::InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl)),
                row->iface,
                &decls,
                &srcs,
            )

            // A missing associated type first: every requirement that names
            // it then fails too, and only it says why.
            for var i: usize = 0; i < row->witnesses.size() && i < decls.size(); ++i {
                if row->witnesses[i] != &null {
                    continue
                }

                var *ta? = dyn_cast<Declarations::TypeAliasDecl>(decls[i])
                if ta != &null {
                    areq = ta
                    asrc = srcs[i]
                    break
                }
            }

            for var i: usize = 0; areq == &null && i < row->witnesses.size() && i < decls.size(); ++i {
                if row->witnesses[i] != &null {
                    continue
                }

                var *f? = dyn_cast<Declarations::FunctionDecl>(decls[i])
                if f == &null {
                    continue
                }

                req     = f
                rsrc    = srcs[i]
                missing = self._req_name(req)
                break
            }
        }

        if row != &null && row->clash != &null {
            self._report_clash(at, b, xs, is, row, e)
            return
        }

        if areq != &null {
            var an    = self.tu.decl_name(areq)
            var dd    = Deduction(self.sc, &null)
            var *sup? = dd.assoc_witness(x, unwrap!(row)->iface, areq)
            if sup != &null && !isa_and_present<AssocType>(canon_unqual(sup)) {
                // Supplied, but not meeting the associated type's own bounds.
                var ss = self.tu.str(sup)
                var bd = self.sc->diag->report(
                    DiagID::SC161E,
                    at.start,
                    f"'{xs}' does not conform to '{is}': its associated type '{an}' is '{ss}', which does not meet the bounds '{an}' declares",
                )

                bd.first(at)
                if b != &null {
                    bd.note(b->range.start, f"required by this bound")->child_first(
                        b->range,
                    )
                }

                bd.note(
                    areq->range.start,
                    f"'{an}' and its bounds are declared here",
                )->child_first(areq->range)

                // Why it misses: a bound met only through a private member
                // gets the note and the `pub` fix-it SC162E gives.
                var brows: [*ConformanceRow]
                var *ub? = self._unmet_assoc_bound(
                    unwrap!(sup),
                    unwrap!(areq),
                    x,
                    if (asrc != &null) => (asrc) else => unwrap!(row)->iface,
                    &brows,
                )

                if ub != &null && ub->hidden != &null && self._sees(ub->hidden) {
                    self._hidden_member_notes(&bd, unwrap!(ub->hidden))
                }

                if e != &null {
                    self.chain_notes(&bd, e)
                }

                bd.emit()
                return
            }

            // Two interfaces x declares each give the inherited requirement a
            // default, and they differ: which one applies would depend on the
            // path (interfaces.md, Associated types and inheritance), so none
            // does. x has to say.
            var dtys:   [*Type]
            var dnodes: [*Type]
            var dins:   [*Decl]
            dd.derived_defaults(x, areq, &self.ml, &dtys, &dnodes, &dins)
            if dtys.size() > 1 {
                var d0 = self.tu.str(dtys[0])
                var d1 = self.tu.str(dtys[1])
                var i0 = self.tu.decl_name(dins[0])
                var i1 = self.tu.decl_name(dins[1])
                var cd = self.sc->diag->report(
                    DiagID::SC161E,
                    at.start,
                    f"'{xs}' does not conform to '{is}': its interfaces give associated type '{an}' two defaults, '{d0}' from '{i0}' and '{d1}' from '{i1}'",
                )

                cd.first(at)
                if b != &null {
                    cd.note(b->range.start, f"required by this bound")->child_first(
                        b->range,
                    )
                }

                cd.note(dnodes[0]->range.start, f"'{i0}' gives it '{d0}' here")->child_first(
                    dnodes[0]->range,
                )

                cd.note(
                    dnodes[1]->range.start,
                    f"'{i1}' gives it '{d1}' here; declare 'type {an} = ...' in '{xs}' to choose",
                )->child_first(dnodes[1]->range)
                if e != &null {
                    self.chain_notes(&cd, e)
                }

                cd.emit()
                return
            }

            // Declared, but not in the requirement's shape: a generic
            // associated type needs a generic alias of its arity, and a plain
            // one a plain alias.
            var acands: [*Decl]
            var *aimms?         = self.sc->ctx->get_imm_table()
            self.ml.lookup(
                x,
                DeclName::ident(unwrap!(aimms)->intern_ident_copy(an)),
                &acands,
            )

            for var i: usize = 0; i < acands.size(); ++i {
                var *al? = dyn_cast<Declarations::TypeAliasDecl>(acands[i])

                if al == &null
                    || al->is_associated
                    || al->generic_params.size() == areq->generic_params.size() {
                    continue
                }

                var want = areq->generic_params.size()
                var have = al->generic_params.size()
                var sd = self.sc->diag->report(
                    DiagID::SC161E,
                    at.start,
                    f"'{xs}' does not conform to '{is}': its '{an}' takes {have} generic parameter(s), and the associated type takes {want}",
                )

                sd.first(at)
                if b != &null {
                    sd.note(b->range.start, f"required by this bound")->child_first(
                        b->range,
                    )
                }

                sd.note(al->range.start, f"'{xs}' declares '{an}' here")->child_first(
                    al->range,
                )

                sd.note(areq->range.start, f"'{an}' is required here")->child_first(
                    areq->range,
                )

                if e != &null {
                    self.chain_notes(&sd, e)
                }

                sd.emit()
                return
            }

            // interfaces.md, Defaults: a structural conformer declares every
            // associated type; only an explicit `impl` takes a default.
            var ad = self.sc->diag->report(
                DiagID::SC161E,
                at.start,
                f"'{xs}' does not conform to '{is}': it declares no associated type '{an}'",
            )

            ad.first(at)
            if b != &null {
                ad.note(b->range.start, f"required by this bound")->child_first(
                    b->range,
                )
            }

            if areq->aliased != &null && unwrap!(row)->declared == &null {
                ad.note(
                    areq->range.start,
                    f"'{an}' has a default, but a default applies only to a type that declares 'impl {is}'",
                )->child_first(areq->range)
            } else {
                ad.note(areq->range.start, f"'{an}' is required here")->child_first(
                    areq->range,
                )
            }

            if e != &null {
                self.chain_notes(&ad, e)
            }

            ad.emit()
            return
        }

        var msg      = f"'{xs}' does not conform to '{is}'"
        var req_note = f"'{missing}' is required here"
        if req != &null && decl_is_ctor_requirement(req) {
            // Named as the conformer's constructor would be, since that is what
            // is missing: the requirement's own name is the interface's.
            var ctor = self._ctor_spelling(
                req,
                x,
                unwrap!(row)->iface,
                cast<Declarations::InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl)),
            )

            msg      = f"'{xs}' does not conform to '{is}': no constructor '{ctor}'"
            req_note = "the constructor is required here"
            // A lifecycle requirement asks for a category, which is what to
            // name: the transfer constructor may well be implicit.
            if req->transfer == Declarations::TransferKind::Copy {
                msg = f"'{xs}' does not conform to '{is}': '{xs}' is not a COPY type"
            }

            if req->transfer == Declarations::TransferKind::Move {
                msg = f"'{xs}' does not conform to '{is}': '{xs}' is neither COPY nor MOVE"
            }
        } else if missing.size() > 0 && unwrap!(row)->hidden != &null && self._sees(unwrap!(row)->hidden) {
            // Hidden by its visibility, not by an import (_witness_access_ok).
            var *hr? = unwrap!(row)->hidden
            var hn   = self._req_name(cast<Declarations::FunctionDecl>(unwrap!(hr)))
            var b2 = self.sc->diag->report(
                DiagID::SC162E,
                at.start,
                f"'{xs}' does not conform to '{is}': its '{hn}' is not public, and its file declares no 'impl {is}'",
            )

            b2.first(at)
            self._lang_ask_note(&b2)
            if b != &null {
                b2.note(b->range.start, f"required by this bound")->child_first(
                    b->range,
                )
            }

            if req != &null {
                b2.note(req->range.start, req_note)->child_first(req->range)
            }

            self._hidden_member_notes(&b2, unwrap!(hr))

            if e != &null {
                self.chain_notes(&b2, e)
            }

            b2.emit()
            return
        } else if missing.size() > 0 && unwrap!(row)->hidden != &null {
            msg = f"'{xs}' does not conform to '{is}' here: '{missing}' is implemented by an extension this file does not import"
        } else if missing.size() > 0 {
            msg = f"'{xs}' does not conform to '{is}': no member '{missing}' with the requirement's signature"
        }

        // A tuple misses `==` or `hash` only through an element: name it.
        if req != &null && self._is_tuple_slot(x, req) {
            var mi = self._tuple_element_miss(x, rsrc)
            if mi != usize::MAX {
                var es = self.tu.str(self.tu.tuple_elems(self._canon(x))[mi])
                var ss = self.tu.str(rsrc)
                msg = f"'{xs}' does not conform to '{is}': element {mi}, '{es}', does not conform to '{ss}'"
            }
        }

        var d = self.sc->diag->report(DiagID::SC162E, at.start, msg.copy())
        d.first(at)
        self._lang_ask_note(&d)
        if b != &null {
            d.note(b->range.start, f"required by this bound")->child_first(
                b->range,
            )
        }

        if req != &null {
            d.note(req->range.start, req_note)->child_first(req->range)
            if self._lang_ask {
                self._near_miss_note(&d, x, iface, unwrap!(req))
            }

            var copy_req = self._is_copy_requirement(
                cast<Declarations::InterfaceDecl>(unwrap!(unwrap!(row)->iface_decl)),
                req,
            )

            if copy_req {
                self._note_not_copyable(&d, at, x, xs, is)
            } else {
                self._note_by_value(&d, x, rsrc, unwrap!(req))
                self._note_view_gate(&d, x, xs, unwrap!(req))
                self.ml.note_unapplied_extension(&d, x, self._name_of(unwrap!(req)), missing)
            }

            var dc = if (req->transfer != Declarations::TransferKind::NotTransfer
                         || copy_req) => (self.dropped_copy(x))
                     else => DroppedCopy{}
            if dc.ctor != &null {
                var es = if (dc.element != &null) => (self.tu.str(dc.element)) else => "its element"
                d.note(
                    dc.ctor->range.start,
                    f"'{xs}' declares a copy constructor, but its requirements do not hold here: '{es}' cannot be copied",
                )->child_first(dc.ctor->range)
            }
        }

        var *hx? = if (unwrap!(row)->hidden != &null) => (decl_extension_of(unwrap!(row)->hidden)) else => &null
        if missing.size() > 0 && hx != &null && hx->gate != &null {
            // A conditional extension: what is missing is a declaration of
            // the path its clause asks about, not an import of its file.
            var need = ""
            for var gi: usize = 0; gi < unwrap!(hx->gate)->paths.size(); ++gi {
                if gi > 0 {
                    need += "', '"
                }

                need += unwrap!(hx->gate)->paths[gi]
            }

            d.note(
                unwrap!(row->hidden)->range.start,
                f"this extension member implements it only in a file that declares '{need}'; this file does not",
            )->child_first(unwrap!(row->hidden)->range)
        } else if missing.size() > 0 && unwrap!(row)->hidden != &null {
            d.note(
                unwrap!(row->hidden)->range.start,
                "this extension member implements it, in a file this one does not import; import its module here to use the conformance",
            )->child_first(unwrap!(row->hidden)->range)
        }

        if e != &null {
            self.chain_notes(&d, e)
        }

        d.emit()
    }

    /// Requirement `m` of `src` is missed by `x` only because the member
    /// takes by value what the requirement passes `const`, and the type
    /// cannot be copied: the note at that parameter, with the edit. False
    /// when that is not why.
    priv fn _note_by_value(self,
                           d:   *DiagBuilder,
                           x:   *Type,
                           src: *Type?,
                           m:   *Declarations::FunctionDecl) -> bool {
        if src == &null {
            return false
        }

        self._lost_param = &null
        self._implementation(x, src, self._iface_decl(src), m)
        var *p? = self._lost_param
        if p == &null {
            return false
        }

        var pn = self.tu.decl_name(p)
        var ts = self.tu.str(self._lost_type)
        d->note(
            p->range.start,
            f"'{pn}' is taken by value here, but the requirement passes it 'const', and '{ts}' cannot be copied: write 'const {pn}'",
        )->child_first(p->range)
        if !decl_is_imported(p) && p->name.range.start.is_valid() {
            d->insert(
                p->name.range.start,
                "const ",
                f"take '{pn}' as the requirement passes it",
            )
        }

        return true
    }

    /// Why `x` does not meet the Copyable lang item, on `d`: it has a
    /// `copy` of another shape, which stands in place of its copy
    /// constructor; or it is an array; or it is not a COPY type, and then
    /// the method to declare is named.
    /// A fixed array has requirement `req` only through its slice view
    /// (_array_view_home), whose member is declared in an extension bounded
    /// on the element: when that bound is what fails, the note names the
    /// element that does not conform, at the bound.
    priv fn _note_view_gate(self,
                            d:        *DiagBuilder,
                            x:        *Type?,
                            const xs: string,
                            req:      *Declarations::FunctionDecl) {
        var *h? = self._array_view_home(x)
        if h == x {
            return
        }

        var cands: [*Decl]
        self.ml.lookup(h, self._name_of(req), &cands)
        for var i: usize = 0; i < cands.size(); ++i {
            var *cf? = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if cf == &null {
                continue
            }

            var ub = self.unmet_extension_blocker(unwrap!(cf), h)
            if ub.bound == &null || ub.x == &null || ub.iface == &null {
                continue
            }

            var an = self.tu.str(ub.x)
            var bn = self.tu.str(ub.iface)
            d->note(
                unwrap!(ub.bound)->range.start,
                f"an array has '{self._req_name(req)}' only where its element does: '{an}' does not conform to '{bn}'",
            )->child_first(unwrap!(ub.bound)->range)
            return
        }
    }

    priv fn _note_not_copyable(self,
                               d:        *DiagBuilder,
                               at:       SourceRange,
                               x:        *Type?,
                               const xs: string,
                               const is: string) {
        var cands: [*Decl]
        var *imms?         = self.sc->ctx->get_imm_table()
        self.ml.lookup(
            x,
            DeclName::ident(unwrap!(imms)->intern_ident_copy("copy")),
            &cands,
        )

        // A `copy` the instance does not have (_dropped_from, or a member
        // of an extension whose bound it does not meet) is no declaration
        // of the wrong shape: the type is merely not copyable.
        var own:  *Decl? = null
        var gated        = ImplBlocker{}
        for var i: usize = 0; i < cands.size() && own == &null; ++i {
            if self._is_cxx_member(cands[i]) {
                continue // C++'s own operation, not Kairo's `copy` (_implementation)
            }

            var *cf? = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if cf == &null {
                own = cands[i]
                continue
            }

            if self._dropped_from(cf, x) {
                continue
            }

            var ub = self.unmet_extension_blocker(cf, x)
            if ub.bound == &null {
                own = cands[i]
            } else if gated.bound == &null {
                gated = ub
            }
        }

        if own == &null && gated.bound != &null && gated.x != &null && gated.iface != &null {
            var an = self.tu.str(gated.x)
            var bn = self.tu.str(gated.iface)
            d->note(
                at.start,
                f"'{xs}' is not a COPY type, and its 'copy' is declared only where '{an} impl {bn}'",
            )

            d->note(
                gated.bound->range.start,
                f"'{xs}' has 'copy' only where '{an} impl {bn}': '{an}' does not conform to '{bn}'",
            )->child_first(gated.bound->range)
            return
        }

        if own != &null {
            d->note(
                own->range.start,
                f"'{xs}' declares this 'copy', so its copy constructor does not stand in for one: '{is}' needs 'fn copy(const self) -> Self'",
            )->child_first(decl_name_tok(own).range)
            return
        }

        var *c? = self._canon(x)
        if c != &null && isa<FixedArrayType>(c) {
            d->note(
                at.start,
                "an array is not copyable: view it through a slice, or copy its elements",
            )

            return
        }

        d->note(
            at.start,
            f"'{xs}' is not a COPY type, so it has no implicit 'copy': declare 'fn copy(const self) -> Self' on it",
        )
    }

    /// Detached `row` found an implementation of (`xs`, `is`) that this
    /// TU sees and that differs from the table's, or a second one this TU
    /// sees too (ConformanceRow::clash): one conformance with two
    /// implementations, which no TU's C++ can hold both of (one witness
    /// specialization per conformance, ODR).
    priv fn _report_clash(self,
                          at:       SourceRange,
                          b:        *ConstraintExpr?,
                          const xs: string,
                          const is: string,
                          row:      *ConformanceRow,
                          e:        *InstanceEntry?) {
        var *other?        = row->clash
        var mine:   *Decl? = null
        var theirs: *Decl? = null
        for var i: usize = 0; i < row->witnesses.size() && i < unwrap!(other)->witnesses.size(); ++i {
            var *m? = row->witnesses[i]
            var *t? = unwrap!(other)->witnesses[i]
            if m != &null && t != &null && self._entity(m) != self._entity(t) {
                mine   = m
                theirs = t
                break
            }
        }

        var both = theirs != &null && self._sees(theirs)
        var d = self.sc->diag->report(
            DiagID::SC163E,
            at.start,
            if (both) => (f"'{xs}' conforms to '{is}' through two implementations visible here; a conformance has one implementation")
            else => (f"'{xs}' conforms to '{is}' through a different implementation here than elsewhere in the program; a conformance has one implementation"),
        )

        d.first(at)
        if b != &null {
            d.note(b->range.start, f"required by this bound")->child_first(
                b->range,
            )
        }

        if mine != &null {
            d.note(
                unwrap!(mine)->range.start,
                if (both) => ("this implementation is visible here") else => ("this implementation is the one visible here"),
            )->child_first(unwrap!(mine)->range)

            d.note(
                unwrap!(theirs)->range.start,
                if (both) => ("and so is this one") else => ("this one implements it for another file of the program"),
            )->child_first(unwrap!(theirs)->range)
        }

        if e != &null {
            self.chain_notes(&d, e)
        }

        d.emit()
    }
}
