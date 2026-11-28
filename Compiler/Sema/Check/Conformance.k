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
    InstanceEntry,
    InstanceLatch,
    PartialPredValue,
}
import AST::Context::SymbolTable::DeclName
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_cxx_spelling,
    decl_extension_of,
    decl_fields,
    decl_generic_params,
    decl_implements,
    decl_is_ctor_requirement,
    decl_is_imported,
    decl_is_instance,
    decl_methods,
    decl_name_tok,
    decl_only_forward,
    decl_pattern,
    decl_requires_clause,
    visibility_decl,
}
import AST::ExprFacts::callee_decl
import AST::Kind::ExprKind::ExprKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    AllocNames,
    GlobalAllocFn,
    LowerTargets,
    WellKnownType,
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
    RecordType,
    canon_unqual,
    is_c_character,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    AlignOfExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ConstraintExpr,
    PackExpansionExpr,
    ParenExpr,
    SizeOfExpr,
    SubscriptExpr,
    TypeTraitExpr,
    TypeTraitKind,
    UnaryOperatorExpr,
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
}
import AST::OperatorFacts::{
    OperatorFacts,
    op_decl_name,
}
import AST::ParamMode::param_mode_prefix
import AST::VisibilityFacts::default_visibility_of
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleCategory,
    LifecycleFailure,
    LifecycleTri,
    lifecycle_of,
}
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::MemberLookup::{
    MemberLookup,
    extension_visible,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::Conversion::ImplicitRank
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    conjuncts,
    constraint_conjuncts,
}
import Support::Tuning::CLAUSE_NORMAL_MAX
import Token::TokenKind::TokenKind

/// The dependent uses in a generic body that name instances of their own
/// once the body's parameters are known: calls whose callee's arguments are
/// still dependent (CallExpr::dep_args), and dependent record types.
/// Collected, not checked: ConformanceChecking substitutes and checks them
/// per instance of the enclosing generic.
pub class _NestedUses derives RecursiveASTVisitor<_NestedUses> {
    pub var calls: [unsafe *CallExpr]
    pub var types: [unsafe *Type]
    /// Parallel to `types`: where each was found, the hop note's place.
    pub var type_at: [SourceRange]
    fn _NestedUses(self) { }

    fn visit_expr(self, e: unsafe *Expr) -> bool {
        if e == &null || e->is_poisoned() {
            return true
        }

        if e->type_ != &null && e->type_->is_dependent() {
            self.types.push(e->type_)
            self.type_at.push(e->range)
        }

        if e->kind != ExprKind::CallExpr {
            return true
        }

        var unsafe *c = cast<CallExpr>(e)
        if c->dep_args.size() > 0 {
            self.calls.push(c)
        }

        return true
    }

    fn visit_type(self, t: unsafe *Type) -> bool {
        if t != &null && t->is_dependent() {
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
    /// conditions are walked.
    fn traverse_conditional_stmt(self,
                                 n: unsafe *Statements::ConditionalStmt) -> unsafe *Statements::ConditionalStmt {
        if n == &null || !n->is_eval {
            return RecursiveASTVisitor<_NestedUses>::traverse_conditional_stmt(
                self,
                n,
            )
        }

        var unsafe *c = n
        while c != &null {
            if c->cond != &null {
                self.dispatch_expr(c->cond)
            }

            if c->else_ == &null || !isa<Statements::ConditionalStmt>(c->else_) {
                break
            }

            c = cast<Statements::ConditionalStmt>(c->else_)
        }

        return n
    }
}

/// A requires-clause predicate known false, and the type whose missing
/// copy made it so, when one predicate names it (else null).
pub struct PredFalse {
    pub var known:   bool         = false
    pub var blocker: unsafe *Type = &null
}

/// ConformanceChecking::clause_false: the first conjunct of a `requires`
/// clause known false under a deduction (`part`), and why, in words.
/// One atomic constraint of a `requires` clause in normal form
/// ([temp.constr.normal]), as ConformanceChecking::more_constrained compares
/// them. `P impl I` with a concrete `I` is identified by what it tests, as
/// the concept `I_c<P>` it is emitted as is: P by its position in the
/// candidate's own parameter list (`param`), or by the parameter itself
/// when it is another declaration's (`gp`, a class's). Every other atom,
/// a negation, a value predicate, a `derives` test or a dependent bound, is
/// identified by where it is written (`expr`), as C++ identifies an atomic
/// constraint that is not a concept-id by its appearance in the source.
/// ClauseAtom::param of an extension's parameter: its index past this, so
/// it meets no parameter of the member's own.
eval EXT_PARAM_BASE: u32 = 0x10000

struct ClauseAtom {
    pub var param: u32          = 0
    pub var gp:    unsafe *Decl = &null
    pub var iface: unsafe *Type = &null
    pub var expr:  unsafe *Expr = &null
}

pub struct ClauseFalse {
    pub var known: bool         = false
    pub var part:  unsafe *Expr = &null
    pub var why:   string       = ""
}

/// ConformanceChecking::dropped_copy: the record's `@copy` constructor an
/// instance loses to its `requires` (null when the instance keeps its
/// copy), and the type argument that cannot be copied (null when no
/// predicate names one).
pub struct DroppedCopy {
    pub var ctor:    unsafe *Declarations::FunctionDecl = &null
    pub var element: unsafe *Type                       = &null
}

/// A `P impl I` conjunct of a member's clause that an instance's argument
/// for P does not meet (ConformanceChecking::_impl_blocker).
struct ImplBlocker {
    pub var bound: unsafe *ConstraintExpr = &null
    pub var x:     unsafe *Type           = &null
    pub var iface: unsafe *Type           = &null
    /// The rows of the conjuncts that hold, for the instance the member
    /// is emitted with.
    pub var rows: cxx::std::vector<unsafe *ConformanceRow>
}

/// Whether a member `f` of a bounded `extend` block does not exist for a
/// receiver of type `receiver`: the test overload resolution makes of an
/// extension member's candidacy. The block's parameters are bound from the
/// receiver (Deduction::bind_from_extension; a receiver the block's target
/// does not match fails), then its clause is asked
/// (ConformanceChecking::extension_clause_false). A clause that cannot be
/// decided, as for a dependent receiver, does not fail. False for a member
/// of no extension or of one without bounds.
pub fn extension_bounds_fail(sc:       unsafe *SemaContext,
                             f:        unsafe *Declarations::FunctionDecl,
                             receiver: unsafe *Type) -> bool {
    if f == &null || receiver == &null {
        return false
    }

    var ded = Deduction(sc, &null)
    if !ded.bind_from_extension(f, receiver) {
        return true
    }

    var cc = ConformanceChecking(sc)
    return cc.extension_clause_false(f, unsafe &ded).known
}

pub class ConformanceChecking derives RecursiveASTVisitor<ConformanceChecking> {
    pub var  sc: unsafe *SemaContext
    priv var tu: TypeUtil
    priv var ml: MemberLookup

    fn ConformanceChecking(self, sc: unsafe *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
        self.ml = MemberLookup(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var unsafe *tu = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.ml.index_extensions()
        self._indexed = true
        self.run(tu)

        for var i: usize = 0; i < self._rangeless.size(); ++i {
            self._check_instance(self._rangeless[i], self._rangeless_at[i])
        }

        // What the instances this TU uses reach, to the fixpoint: their
        // nonconformance is this TU's to report, beside its own.
        self.discover()
        self._check_global_allocator()
    }

    /// A call in a body whose `requires` grants a bound (TypeUtil::body_clauses)
    /// is checked with that bound in force (_open_bound_holds).
    fn traverse_function_decl(self,
                              n: unsafe *Declarations::FunctionDecl) -> unsafe *Declarations::FunctionDecl {
        var saved = self.tu.enter_body(n)
        var unsafe *out = RecursiveASTVisitor<ConformanceChecking>::traverse_function_decl(
            self,
            n,
        )

        self.tu.leave_body(saved)
        return out
    }

    /// `@set_global_allocator(A)`: A is a class or struct with the five
    /// static functions the strong `kairo_global_*` forwarders call
    /// (EmitIR::_global_allocator), each found by name. Their signatures
    /// are checked by clang against the forwarders: the interface
    /// they make up (FullAllocator) lives in the builtin, which this TU
    /// cannot name from here. Without this, a missing one is a clang error
    /// in generated code.
    priv fn _check_global_allocator(self) {
        var unsafe *tu = self.sc->tu
        if tu == &null || tu->global_alloc == &null {
            return
        }

        var unsafe *ta = dyn_cast<Declarations::TypeAliasDecl>(tu->global_alloc)
        if ta == &null || ta->aliased == &null || ta->aliased->is_poisoned() {
            return
        }

        var        at = tu->global_alloc_at
        var unsafe *c = canon_unqual(ta->aliased->canonical)
        if c == &null { // T reported the name.
            return
        }

        var unsafe *rd = if (isa<RecordType>(c)) => (cast<RecordType>(c)->decl) else => &null
        if rd == &null
            || (!isa<Declarations::ClassDecl>(rd)) && !isa<Declarations::StructDecl>(rd) {
            var b = self.sc->diag->report(
                DiagID::SC141E,
                at.start,
                f"'{self.tu.str(c)}' cannot be the global allocator: only a class or struct with static allocator functions can",
            )

            b.first(ta->aliased->range)
            b.emit()
            return
        }

        var names: [string]
        for var k: usize = 0; k < (GlobalAllocFn::COUNT as u8 as usize); ++k {
            names.push(
                AllocNames::global_alloc_member((k as u8) as GlobalAllocFn),
            )
        }

        var unsafe *imms = self.sc->ctx->get_imm_table()
        if imms == &null {
            return
        }

        for var i: usize = 0; i < names.size(); ++i {
            var cands = cxx::std::vector<unsafe *Decl>()
            self.ml.lookup(
                c,
                DeclName::ident(imms->intern_ident_copy(names[i])),
                unsafe &cands,
            )

            // A private or protected one is not callable from the
            // forwarders, which are free functions outside the class.
            var found                                      = false
            var hidden: unsafe *Declarations::FunctionDecl = &null
            for var j: usize = 0; j < cands.size(); ++j {
                var unsafe *f = dyn_cast<Declarations::FunctionDecl>(cands[j])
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

                hb.first(ta->aliased->range)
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

            b.first(ta->aliased->range)
            b.note(
                DiagCode(DiagID::SC141N),
                rd->range.start,
                "the global allocator needs static alloc, free, resize, realloc and alloc_zeroed (FullAllocator)",
            )->child_first(rd->range)
            b.emit()
        }
    }

    fn visit_expr(self, e: unsafe *Expr) -> bool {
        if e == &null || e->is_poisoned() {
            return true
        }

        if e->range.start.is_valid() {
            self._cur_at = e->range
        }

        // A bounded record's instance is an instantiation site wherever its
        // type turns up: written, inferred, or as an argument of another.
        if e->type_ != &null {
            self._check_type(e->type_, e->range, 0)
        }

        // A generic operator's instance (`s |= o` through an extension's
        // `op |=`, a member template's `op []`) is an instantiation site,
        // as a call's is: its bounds are checked and their rows go with it.
        var unsafe *oi = self._op_instance(e)
        if oi != &null {
            self._check_instance(oi, e->range)
        }

        if e->kind == ExprKind::SubscriptExpr {
            // `r[i]` / `r[i] = v` through a record's `op []` / `op []=`.
            var unsafe *sx = cast<SubscriptExpr>(e)
            var unsafe *of = dyn_cast<Declarations::FunctionDecl>(
                sx->resolved_op,
            )

            if of != &null && !sx->op_via_free && sx->base != &null {
                self._check_member_requires_on(
                    of,
                    sx->base->type_,
                    sx->range,
                    &null,
                )
            }
        }

        if e->kind != ExprKind::CallExpr {
            self._check_fn_value(e)
            self._check_copy_value(e)
            return true
        }

        var unsafe *c  = cast<CallExpr>(e)
        var unsafe *ie = c->instance
        if ie != &null {
            self._check_instance(ie, c->range)
        }

        self._check_qualified(c)
        self._check_copy_call(c)
        self._check_member_requires(c)
        return true
    }

    /// The instance of the generic operator operator node `e` resolved
    /// to (OperatorTyping::_record, MemberTyping), or null.
    priv fn _op_instance(self, e: unsafe *Expr) -> unsafe *InstanceEntry {
        match e->kind {
            case ExprKind::BinaryOperatorExpr {
                return cast<BinaryOperatorExpr>(e)->op_instance
            } case ExprKind::UnaryOperatorExpr {
                return cast<UnaryOperatorExpr>(e)->op_instance
            } case ExprKind::AssignOperatorExpr {
                return cast<AssignOperatorExpr>(e)->op_instance
            } case ExprKind::SubscriptExpr {
                return cast<SubscriptExpr>(e)->op_instance
            } default {
                return &null
            }
        }
    }

    /// # a generic record's member `requires` at a call

    /// A call of a generic record's method whose `requires` has value
    /// predicates, on a concrete instance: each predicate at the receiver's
    /// arguments, and a false one is the error here, in Kairo's words.
    /// Codegen spells the predicates as the member's trailing C++ clause
    /// (Speller::member_requires), which is what refuses a call this
    /// cannot decide: a record's layout, a trait only C++ answers.
    priv fn _check_member_requires(self, c: unsafe *CallExpr) {
        var unsafe *f = dyn_cast<Declarations::FunctionDecl>(callee_decl(c))
        if f == &null {
            return
        }

        var unsafe *ch = dyn_cast<ChainExpr>(self.tu.strip_parens(c->callee))
        if ch == &null || ch->steps.size() == 0 {
            return
        }

        var rt: unsafe *Type = &null
        if ch->steps.size() >= 2 {
            rt = ch->steps.get(ch->steps.size() - 2)->resolved_type
        } else if ch->base != &null {
            rt = ch->base->type_
        }

        self._check_member_requires_on(f, rt, c->range, c->instance)
    }

    /// _check_member_requires for method `f0` called on a receiver of type
    /// `rt`, reported at `at`. `inst` is the call's own instance (a
    /// generic member's, an extension member's), or null: its arguments
    /// bind the member's and the extension's parameters.
    priv fn _check_member_requires_on(self,
                                      f0:   unsafe *Declarations::FunctionDecl,
                                      rt:   unsafe *Type,
                                      at:   SourceRange,
                                      inst: unsafe *InstanceEntry) {
        var unsafe *f = f0
        var unsafe *fr = dyn_cast<Declarations::FunctionDecl>(
            NameLookup::representative(unsafe (f as unsafe *Decl)),
        )

        if fr != &null {
            f = fr
        }

        if f->requires_clause == &null || !f->is_method() {
            return
        }

        var unsafe *rec = self._receiver_record(rt)
        if rec == &null {
            return
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(rec)
        if inst != &null {
            self._bind_instance(&d, inst, unsafe (f as unsafe *Decl))
        }

        var vps: [unsafe *Expr]
        if f->generic_params.size() == 0 {
            self._value_preds(f->requires_clause, unsafe &vps)
        }

        for var i: usize = 0; i < vps.size(); ++i {
            var v = self._vp(vps[i], unsafe &d, 0)
            if !v.known || v.v != 0 {
                continue
            }

            var rs    = self.tu.str(rec)
            var fname = self._req_name(f)
            var b = self.sc->diag->report(
                DiagID::SC153E,
                at.start,
                f"'{fname}' cannot be called on '{rs}': its 'requires' clause does not hold",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC153N),
                vps[i]->range.start,
                f"this is false for '{rs}'",
            )->child_first(vps[i]->range)
            b.emit()
            return
        }

        // `P impl I` on a parameter of the record, of the extension or of
        // the member: the argument for P must conform. C++ drops the member
        // where it does not. Where every one does, their rows go with the
        // instance the member is emitted with, so its witnesses are the
        // conformer's own specializations, as for a bound in the
        // parameter list.
        var ib = self._impl_blocker(f, rec, unsafe &d)
        if ib.bound == &null {
            self.sc->instances->add_rows(
                self._member_home(inst, rec),
                unsafe &ib.rows,
            )

            return
        }

        var rs    = self.tu.str(rec)
        var fname = self._req_name(f)
        var b = self.sc->diag->report(
            DiagID::SC153E,
            at.start,
            f"'{fname}' cannot be called on '{rs}': its 'requires' clause does not hold",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC153N),
            ib.bound->range.start,
            f"'{self.tu.str(ib.x)}' does not conform to '{self.tu.str(ib.iface)}'",
        )->child_first(ib.bound->range)
        b.emit()
    }

    /// The first `P impl I` of method `f`'s clause that its argument does
    /// not meet, P a parameter of the record `rec` is an instance of, or
    /// of what else `d` binds (the member's own, its extension's).
    /// `bound` is null when every decidable one holds; `rows` then has
    /// theirs.
    priv fn _impl_blocker(self,
                          f:   unsafe *Declarations::FunctionDecl,
                          rec: unsafe *Type,
                          d:   unsafe *Deduction) -> ImplBlocker {
        var out                              = ImplBlocker{}
        var bounds: [unsafe *ConstraintExpr]
        self._impl_bounds(f->requires_clause, unsafe &bounds)
        var unsafe *rd = self.tu.record_decl(rec)
        if bounds.size() == 0 || rd == &null {
            return out
        }

        var unsafe *pat  = NameLookup::representative(self.tu.pattern_of(rd))
        var        rargs = self.tu.record_args(rec)
        for var i: usize = 0; i < bounds.size(); ++i {
            var unsafe *bd = bounds[i]
            if bd->rhs == &null || bd->rhs->canonical == &null {
                continue
            }

            var        x:  unsafe *Type = &null
            var unsafe *gp              = self._param_named(bd, pat)
            if gp != &null {
                if gp->is_pack || (gp->index as usize) >= rargs.size() {
                    continue
                }

                x = canon_unqual(rargs[gp->index as usize])
            } else {
                x = self._bound_arg(bd, d)
            }

            var unsafe *iface = canon_unqual(bd->rhs->canonical)
            if iface->is_dependent() {
                iface = d->substitute(iface)
            }

            if x == &null || iface == &null || x->is_dependent() || iface->is_dependent() {
                continue
            }

            var unsafe *row = self.conforms(x, iface)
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
    priv fn _bound_arg(self, c: unsafe *ConstraintExpr, d: unsafe *Deduction) -> unsafe *Type {
        var unsafe *ch = dyn_cast<ChainExpr>(self.tu.strip_parens(c->lhs))
        if ch != &null && ch->steps.size() > 0 {
            var unsafe *st = ch->steps.get(ch->steps.size() - 1)
            if st->resolved_type == &null || !isa<AssocType>(canon_unqual(st->resolved_type)) {
                return &null
            }

            var unsafe *s = d->substitute(canon_unqual(st->resolved_type))
            return if (s != &null) => (canon_unqual(s)) else => &null
        }

        var unsafe *id = dyn_cast<NamedIdentExpr>(self.tu.strip_parens(c->lhs))
        if id == &null {
            return &null
        }

        var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        var unsafe *x = d->lookup(gp->owner, gp->index)
        if x == &null {
            x = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        return if (x != &null) => (canon_unqual(x)) else => &null
    }

    /// The instance a member called on `rec` is emitted with: the call's
    /// own (`inst`) when it has one, else the record's.
    priv fn _member_home(self,
                         inst: unsafe *InstanceEntry,
                         rec:  unsafe *Type) -> unsafe *InstanceEntry {
        if inst != &null {
            return inst
        }

        var unsafe *rd = self.tu.record_decl(rec)
        if rd == &null {
            return &null
        }

        var args = cxx::std::vector<unsafe *Type>()
        var ra   = self.tu.record_args(rec)
        for var i: usize = 0; i < ra.size(); ++i {
            args.push_back(ra[i])
        }

        return self.sc->instances->find(
            NameLookup::representative(self.tu.pattern_of(rd)),
            unsafe &args,
        )
    }

    /// The concrete record a method is called on, through pointers,
    /// references and `?`; null for anything else or a dependent one.
    priv fn _receiver_record(self, t: unsafe *Type) -> unsafe *Type {
        var unsafe *c     = self._canon(t)
        var        n: u32 = 0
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

        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return &null
        }

        return c
    }

    /// The value conjuncts of clause `e` (not `impl` / `derives`).
    priv fn _value_preds(self, e: unsafe *Expr, out: unsafe *[unsafe *Expr]) {
        var leaves = cxx::std::vector<unsafe *Expr>()
        conjuncts(e, unsafe &leaves)
        for var i: usize = 0; i < leaves.size(); ++i {
            if !isa<ConstraintExpr>(leaves[i]) {
                out->push(leaves[i])
            }
        }
    }

    /// Predicate `e` under `d`: literals, `!` `&&` `||`, comparisons and
    /// integer arithmetic, `sizeof` / `alignof` of a builtin or a pointer,
    /// the trivially-copyable / -destructible facts (`is_..!(T)` and the
    /// `__builtin_is_...<T>()` lang items), from ClassLifecycle, and a
    /// conformance or `derives` test (_constraint_vp). Anything
    /// else is unknown (InstantiationRegistry::requires_holds is the same
    /// shape for a partial's clause).
    priv fn _vp(self, e: unsafe *Expr, d: unsafe *Deduction, depth: u32) -> PartialPredValue {
        var out = PartialPredValue{}
        if e == &null || depth > 64 {
            return out
        }

        if isa<ParenExpr>(e) {
            return self._vp(cast<ParenExpr>(e)->inner, d, depth + 1)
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
            var unsafe *il = cast<IntegerLiteralExpr>(e)
            if il->get_value_hi() != 0 || il->get_value_lo() > (9223372036854775807 as u64) {
                return out
            }

            out.known = true
            out.v     = (il->get_value_lo() as i64)
            return out
        }

        if isa<SizeOfExpr>(e) || isa<AlignOfExpr>(e) {
            var is_size = isa<SizeOfExpr>(e)
            var unsafe *ta = if (is_size) => (cast<SizeOfExpr>(e)->type_arg)
                             else => cast<AlignOfExpr>(e)->type_arg
            var unsafe *s = self._subst(ta, d)
            if s == &null || (!isa<BuiltinType>(s)) && !isa<PointerType>(s) {
                return out
            }

            if isa<BuiltinType>(s) && cast<BuiltinType>(s)->lang_decl != &null {
                return out
            }

            if s->size_bits == 0 || s->align_bits == 0 || s->size_bits % 8 != 0 {
                return out
            }

            out.known = true
            out.v     = ((if (is_size) => (s->size_bits / 8) else => s->align_bits / 8) as i64)
            return out
        }

        if isa<TypeTraitExpr>(e) {
            var unsafe *tt = cast<TypeTraitExpr>(e)
            return self._trait(
                self._subst(tt->type_arg, d),
                tt->fact == TypeTraitKind::TriviallyCopyable,
            )
        }

        if isa<CallExpr>(e) {
            var unsafe *c      = cast<CallExpr>(e)
            var unsafe *callee = callee_decl(c)
            if callee == &null || c->args.size() != 0 {
                return out
            }

            // `__builtin_is_same<A, B>()`: known once both are concrete.
            if self.tu.decl_name(callee) == "__builtin_is_same" {
                var unsafe *sn = dyn_cast<NamedIdentExpr>(
                    self.tu.strip_parens(c->callee),
                )

                if sn == &null || sn->generic_args.size() != 2 {
                    return out
                }

                var unsafe *l = self._subst(sn->generic_args.get(0)->ty, d)
                var unsafe *r = self._subst(sn->generic_args.get(1)->ty, d)
                if l == &null || r == &null {
                    return out
                }

                out.known = true
                out.v = if (canon_unqual(l) == canon_unqual(r)) => (1) else => 0
                return out
            }

            var copyable = self._is_lang(
                callee,
                WellKnownType::IsTriviallyCopyable,
            )

            if !copyable && !self._is_lang(callee, WellKnownType::IsTriviallyDestructible) {
                return out
            }

            var unsafe *ni = dyn_cast<NamedIdentExpr>(
                self.tu.strip_parens(c->callee),
            )

            if ni == &null || ni->generic_args.size() != 1 {
                return out
            }

            return self._trait(
                self._subst(ni->generic_args.get(0)->ty, d),
                copyable,
            )
        }

        if isa<UnaryOperatorExpr>(e) {
            var unsafe *u = cast<UnaryOperatorExpr>(e)
            var        x  = self._vp(u->operand, d, depth + 1)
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
            var unsafe *bn = cast<BinaryOperatorExpr>(e)
            var        k   = bn->op_token.kind
            var        l   = self._vp(bn->lhs, d, depth + 1)
            if k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
                if l.known && l.v == 0 {
                    out.known = true
                    out.v     = 0
                    return out
                }

                var r = self._vp(bn->rhs, d, depth + 1)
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

                var r = self._vp(bn->rhs, d, depth + 1)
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

            var r = self._vp(bn->rhs, d, depth + 1)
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

            out.known = false
            return out
        }

        return out
    }

    /// `t` with `d`'s bindings, canonical, or null while still dependent.
    priv fn _subst(self, t: unsafe *Type, d: unsafe *Deduction) -> unsafe *Type {
        if t == &null || t->canonical == &null {
            return &null
        }

        var unsafe *s = d->substitute(t->canonical)
        if s == &null {
            return &null
        }

        var unsafe *c = self._canon(s)
        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return &null
        }

        return c
    }

    /// A triviality fact of concrete `t`, from ClassLifecycle.
    priv fn _trait(self, t: unsafe *Type, copyable: bool) -> PartialPredValue {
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

    priv fn _is_lang(self, d: unsafe *Decl, k: WellKnownType) -> bool {
        if d == &null || self.sc->well_known == &null {
            return false
        }

        var unsafe *ld = self.sc->well_known->get(k)
        return ld != &null && NameLookup::representative(d) == NameLookup::representative(ld)
    }

    fn visit_type(self, t: unsafe *Type) -> bool {
        if t != &null && t->range.start.is_valid() {
            self._cur_at = t->range
        }

        if t != &null {
            self._check_type(t, t->range, 0)
        }

        if t != &null && t->canonical != &null && isa<AssocType>(canon_unqual(t->canonical)) {
            self._check_assoc_args(
                cast<AssocType>(canon_unqual(t->canonical)),
                t->range,
            )
        }

        return true
    }

    /// A generic associated type named at concrete arguments (`T::Map<i32>`
    /// of `type <K impl Hash> Map`): each meets its parameter's bounds,
    /// as a generic record's arguments do. A dependent argument is its own
    /// declaration's to bound.
    priv fn _check_assoc_args(self, a: unsafe *AssocType, at: SourceRange) {
        var unsafe *ta = dyn_cast<Declarations::TypeAliasDecl>(a->assoc)
        if ta == &null || a->args.size() == 0 {
            return
        }

        for var k: usize = 0; k < a->args.size() && k < ta->generic_params.size(); ++k {
            var unsafe *x = canon_unqual(a->args[k])
            if x == &null || x->is_dependent() || x->is_instantiation_dependent() {
                continue
            }

            var bs = cxx::std::vector<unsafe *ConstraintExpr>()
            self.tu.assoc_param_bounds(ta, k, &bs)
            for var i: usize = 0; i < bs.size(); ++i {
                var unsafe *c = bs[i]
                if c->rhs == &null || c->rhs->canonical == &null {
                    continue
                }

                var unsafe *iface = canon_unqual(c->rhs->canonical)
                if iface->is_dependent() {
                    continue
                }

                var unsafe *row = self.conforms(x, iface)
                if row == &null || row->ok {
                    continue
                }

                self._report(at, c, x, iface, row)
                return
            }
        }
    }

    fn visit_decl(self, d: unsafe *Decl) -> bool {
        if d == &null || d->is_poisoned() {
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
            var unsafe *x = cast<Declarations::ExtensionDecl>(d)
            var unsafe *t = if (x->target != &null) => (self._canon(x->target)) else => &null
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
    priv fn _check_bases(self, cd: unsafe *Declarations::ClassDecl) {
        if decl_is_instance(unsafe (cd as unsafe *Decl))
            || decl_is_imported(unsafe (cd as unsafe *Decl)) {
            return
        }

        var cn = self.tu.decl_name(unsafe (cd as unsafe *Decl))
        var unsafe *self_rep = NameLookup::representative(
            decl_pattern(unsafe (cd as unsafe *Decl)),
        )

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var unsafe *e = cd->derives_list.get(i)
            if e == &null
                || e->base == &null
                || e->base->is_poisoned()
                || e->base->canonical == &null
                || self.tu.param_edge(e) != &null {
                continue
            }

            var unsafe *c               = canon_unqual(e->base->canonical)
            var        bn               = self.tu.str(c)
            var        why              = ""
            var unsafe *rd              = self.tu.record_decl(c)
            var        bd: unsafe *Decl = &null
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
    priv fn _check_param_bases(self, cd: unsafe *Declarations::ClassDecl) {
        if decl_is_instance(unsafe (cd as unsafe *Decl))
            || decl_is_imported(unsafe (cd as unsafe *Decl)) {
            return
        }

        var seen_one = false
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var unsafe *e = cd->derives_list.get(i)
            var unsafe *g = self.tu.param_edge(e)
            if g == &null {
                continue
            }

            var pn = self.tu.str(unsafe (g as unsafe *Type))
            var cn = self.tu.decl_name(unsafe (cd as unsafe *Decl))
            var gps = decl_generic_params(g->owner)
            var gp: unsafe *Declarations::GenericParamDecl = &null
            if (g->param_index as usize) < gps.size() {
                gp = gps[g->param_index as usize]
            }

            var why = ""
            var own = g->owner != &null
                && NameLookup::representative(g->owner) == NameLookup::representative(
                    unsafe (cd as unsafe *Decl),
                )

            var ncls = self.tu.bound_classes(unsafe (g as unsafe *Type)).size()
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
    priv fn _writes_transfer(self, cd: unsafe *Declarations::ClassDecl) -> bool {
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var unsafe *m = cd->methods[i]
            if m == &null || m->transfer == Declarations::TransferKind::NotTransfer {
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
    priv fn _hides_bound(self, arg: unsafe *Type, bound: unsafe *Type) -> string {
        var sub   = Substitution(self.sc)
        var below = cxx::std::vector<unsafe *Type>()
        var above = cxx::std::vector<unsafe *Type>()
        below.push_back(canon_unqual(arg))
        sub.base_records(arg, &below)
        above.push_back(canon_unqual(bound))
        sub.base_records(bound, &above)
        for var i: usize = 0; i < below.size(); ++i {
            var unsafe *bd = self.sc->record_body(below[i])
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
                var unsafe *ad = self.sc->record_body(above[k])
                if ad == &null {
                    continue
                }

                var an  = self.tu.decl_name(ad)
                var afs = decl_fields(ad)
                var ams = decl_methods(ad)
                for var x: usize = 0; x < fs.size(); ++x {
                    if fs[x] == &null {
                        continue
                    }

                    var nm = self.tu.decl_name(unsafe (fs[x] as unsafe *Decl))
                    for var y: usize = 0; y < afs.size(); ++y {
                        if afs[y] != &null
                            && self.tu.decl_name(
                                unsafe (afs[y] as unsafe *Decl),
                            ) == nm {
                            return f"'{bn}' declares a field '{nm}' that hides the one of '{an}'"
                        }
                    }
                }

                for var x: usize = 0; x < ms.size(); ++x {
                    var unsafe *m = ms[x]
                    if m == &null || m->is_implicit {
                        continue
                    }

                    var nm = self._member_name(m)
                    if nm == bn || nm.size() == 0 {
                        continue // a constructor, a destructor.
                    }

                    for var y: usize = 0; y < ams.size(); ++y {
                        var unsafe *o = ams[y]
                        if o == &null || o->is_operator != m->is_operator {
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
    priv fn _member_name(self, m: unsafe *Declarations::FunctionDecl) -> string {
        if !m->is_operator {
            return self.tu.decl_name(unsafe (m as unsafe *Decl))
        }

        if m->op_token.size() > 0 && m->op_token[0].kind == TokenKind::KwFinally {
            return ""
        }

        return "op " + OperatorFacts::symbol(m)
    }

    /// `a` and `b` take the same parameters after `self`, by canonical type.
    priv fn _same_params(self,
                         a: unsafe *Declarations::FunctionDecl,
                         b: unsafe *Declarations::FunctionDecl) -> bool {
        if a->params.size() != b->params.size() {
            return false
        }

        for var i: usize = 0; i < a->params.size(); ++i {
            var unsafe *pa = a->params[i]
            var unsafe *pb = b->params[i]
            if pa == &null || pb == &null {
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

            if canon_unqual(pa->type_->canonical) != canon_unqual(
                pb->type_->canonical,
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
    priv fn _check_param_base_args(self, e: unsafe *InstanceEntry) {
        if e == &null || e->primary == &null || !e->use_at.start.is_valid() {
            return
        }

        var unsafe *cd = dyn_cast<Declarations::ClassDecl>(e->primary)
        if cd == &null {
            return
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var unsafe *edge = cd->derives_list.get(i)
            var unsafe *g    = self.tu.param_edge(edge)
            if g == &null || g->is_pack || (g->param_index as usize) >= e->args.size() {
                continue
            }

            var unsafe *a = canon_unqual(e->args[g->param_index as usize])
            if a == &null || a->is_dependent() || a->is_instantiation_dependent() {
                continue
            }

            var an  = self.tu.str(a)
            var why = ""
            var unsafe *rd = self.tu.record_decl(a)
            var ac: unsafe *Declarations::ClassDecl = &null
            if rd != &null {
                ac = dyn_cast<Declarations::ClassDecl>(
                    NameLookup::representative(self.tu.pattern_of(rd)),
                )
            }

            if ac == &null {
                why = f"'{an}' is not a class"
            } else if ac->is_final || ac->ffi_is_final {
                why = f"'{an}' is final"
            } else if decl_only_forward(unsafe (ac as unsafe *Decl)) {
                why = f"'{an}' is only forward-declared, so it is not complete here"
            } else if !decl_is_imported(unsafe (ac as unsafe *Decl)) {
                var nd = self.tu.why_no_default(a)
                if nd.size() > 0 {
                    why = f"the base of '{self._inst_name(e)}' is built by its default constructor, and {nd}"
                }
            }

            if why.size() == 0 {
                var bcs = self.tu.bound_classes(unsafe (g as unsafe *Type))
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
                    && !decl_is_imported(unsafe (ac as unsafe *Decl))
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
                f"'{self._inst_name(e)}' cannot derive '{an}': {why}",
            )

            b.first(e->use_at, f"'{self._inst_name(e)}' is instantiated here")
            b.note(
                DiagCode(DiagID::SC352N),
                edge->range.start,
                f"'{self.tu.decl_name(e->primary)}' derives its type parameter here",
            )->child_first(edge->range)
            self.chain_notes(unsafe &b, e)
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
    priv fn _check_assoc_defaults(self, id: unsafe *Declarations::InterfaceDecl) {
        if id->compose_state != 2 {
            return
        }

        for var j: usize = 0; j < id->requirements.size(); ++j {
            var unsafe *rq = id->requirements.get(j)
            if rq->leaf != u32::MAX {
                continue
            }

            var unsafe *ta = dyn_cast<Declarations::TypeAliasDecl>(rq->decl)
            if ta == &null
                || ta->is_poisoned()
                || ta->aliased == &null
                || ta->aliased->canonical == &null {
                continue
            }

            var unsafe *dflt  = canon_unqual(ta->aliased->canonical)
            var        bounds = cxx::std::vector<unsafe *ConstraintExpr>()
            self.tu.assoc_own_bounds(ta, &bounds)
            for var i: usize = 0; i < bounds.size(); ++i {
                var unsafe *c = bounds[i]
                if c->rhs == &null || c->rhs->canonical == &null {
                    continue
                }

                var unsafe *iface = canon_unqual(c->rhs->canonical)
                if iface->is_dependent() {
                    continue
                }

                var ok = true
                if isa<AssocType>(dflt) {
                    ok = false
                    var has = Substitution(self.sc).bound_ifaces(dflt)
                    for var k: usize = 0; k < has.size(); ++k {
                        if self._iface_derives(has[k], iface, 0) {
                            ok = true
                            break
                        }
                    }
                } else if dflt->is_dependent() {
                    continue
                } else {
                    var unsafe *row = self.conforms(dflt, iface)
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
                    ta->aliased->range.start,
                    f"the default of associated type '{nm}' is '{ds}', which does not meet its bound '{is}'",
                )

                b.first(ta->aliased->range)
                b.note(c->range.start, "the bound is declared here")->child_first(
                    c->range,
                )

                b.emit()
            }
        }
    }

    /// Interface type `have` is `want` or derives it.
    priv fn _iface_derives(self, have: unsafe *Type, want: unsafe *Type, depth: u32) -> bool {
        if have == &null || want == &null || depth > 32 {
            return false
        }

        if canon_unqual(have) == canon_unqual(want) {
            return true
        }

        var unsafe *d = self._iface_decl(canon_unqual(have))
        if d == &null {
            return false
        }

        for var i: usize = 0; i < d->derives_list.size(); ++i {
            var unsafe *e = d->derives_list.get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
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
    priv fn _self_type(self, d: unsafe *Decl) -> unsafe *Type {
        var unsafe *rep = NameLookup::representative(d)
        var unsafe *dc0 = d->semantic_dc
        var unsafe *o   = if (dc0 != &null) => (dc0->owner_decl()) else => &null
        for var depth: u32 = 0; o != &null && depth < 32; ++depth {
            if decl_generic_params(o).size() > 0 {
                return &null
            }

            var unsafe *dc = o->semantic_dc
            o = if (dc != &null) => (dc->owner_decl()) else => &null
        }

        var gps  = decl_generic_params(rep)
        var args = cxx::std::vector<unsafe *Type>()
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i] == &null {
                continue
            }

            args.push_back(
                self.sc->types->generic_param(
                    rep,
                    gps[i]->index,
                    gps[i]->is_pack,
                ),
            )
        }

        return self.sc->types->record(rep, unsafe &args)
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
    priv fn _check_declared(self,
                            by:   unsafe *Decl,
                            x:    unsafe *Type,
                            edge: unsafe *Declarations::InheritEdge) {
        if x == &null || edge == &null || edge->base == &null {
            return
        }

        var unsafe *c     = self._canon(x)
        var unsafe *iface = self._canon(edge->base)
        if c == &null || iface == &null {
            return
        }

        var unsafe *idecl = self._iface_decl(iface)
        if idecl == &null {
            return
        }

        // Dependent on anything but `by`'s own parameters (an enclosing
        // generic's), it is not one partial specialization.
        if (c->is_dependent() || iface->is_dependent()) && !isa<RecordType>(c) {
            return
        }

        var unsafe *row = self.conforms(c, iface, by)
        if row == &null {
            return
        }

        if !row->ok {
            self._report_declared(by, edge, c, iface, idecl, row)
            return
        }

        self.sc->instances->declare_row(by, row)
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
                             by:    unsafe *Decl,
                             edge:  unsafe *Declarations::InheritEdge,
                             x:     unsafe *Type,
                             iface: unsafe *Type,
                             idecl: unsafe *Declarations::InterfaceDecl,
                             row:   unsafe *ConformanceRow) {
        if decl_is_instance(by)
            || decl_is_imported(by)
            || decl_is_imported(unsafe (idecl as unsafe *Decl))
            || !edge->range.start.is_valid()
            || row->clash != &null
            || !self._reports_clause(by, iface) {
            return
        }

        var dep                   = x->is_dependent()
        var decls: [unsafe *Decl]
        var srcs:  [unsafe *Type]
        self._reqs(idecl, row->iface, &decls, &srcs)

        var plain         = row->hidden == &null
        var miss: [usize]
        for var i: usize = 0; i < row->witnesses.size() && i < decls.size(); ++i {
            if row->witnesses[i] != &null {
                continue
            }

            var unsafe *ta = dyn_cast<Declarations::TypeAliasDecl>(decls[i])
            if ta != &null {
                if dep && ta->aliased == &null && !self._declares_alias(x, ta) {
                    miss.push(i)
                }

                plain = false
                continue
            }

            var unsafe *m = dyn_cast<Declarations::FunctionDecl>(decls[i])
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
                    || self._is_copy_requirement(
                        self._iface_decl(
                            if (srcs[i] != &null) => (srcs[i]) else => iface,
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
            var unsafe *rq  = decls[miss[k]]
            var        rn   = self._requirement_name(rq)
            var unsafe *src = srcs[miss[k]]
            var        why  = f"'{rn}' is required here"
            if src != &null && canon_unqual(src) != iface {
                why = f"'{rn}' is required here, by '{self.tu.str(src)}', which '{is}' derives"
            }

            if rq->range.start.is_valid() {
                d.note(rq->range.start, why)->child_first(rq->range)
            }

            var unsafe *m = dyn_cast<Declarations::FunctionDecl>(rq)
            if m == &null {
                continue
            }

            var unsafe *near = self._named_member(x, m)
            if near != &null {
                var unsafe *nf = cast<Declarations::FunctionDecl>(near)
                var nat = if (nf->is_operator && nf->op_token.size() > 0) => (nf->op_token[0].range)
                          else => decl_name_tok(near).range
                if nat.start.is_valid() {
                    d.note(
                        nat.start,
                        f"'{rn}' is declared here, with a signature other than the requirement's",
                    )->child_first(nat)
                }

                continue
            }

            var unsafe *sdecl = if (src != &null) => (self._iface_decl(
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

    /// Whether `by`'s clause naming `iface` is the one a failing declared
    /// conformance is reported at, so a redeclared record gets one error:
    /// the definition's clause when the definition names `iface`, else the
    /// first redeclaration that does. An extension is its own.
    priv fn _reports_clause(self, by: unsafe *Decl, iface: unsafe *Type) -> bool {
        var links = self._links(by)
        if links.size() < 2 {
            return true
        }

        var first: unsafe *Decl = &null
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
    priv fn _names_iface(self, d: unsafe *Decl, iface: unsafe *Type) -> bool {
        var edges = decl_implements(d)
        for var i: usize = 0; i < edges.size(); ++i {
            var unsafe *e = edges.get(i)
            if e != &null && e->base != &null && self._canon(e->base) == iface {
                return true
            }
        }

        return false
    }

    /// `d` is the declaration with the body: the defining link of a class,
    /// struct or union, or any other declaration.
    priv fn _is_definition(self, d: unsafe *Decl) -> bool {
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
    priv fn _links(self, d: unsafe *Decl) -> [unsafe *Decl] {
        var out: [unsafe *Decl]
        if isa<Declarations::ClassDecl>(d) {
            var unsafe *h = cast<Declarations::ClassDecl>(d)->first_decl()
            var unsafe *c = h
            while true {
                out.push(unsafe (c as unsafe *Decl))
                c = c->next_in_chain()
                if c == h {
                    break
                }
            }
        } else if isa<Declarations::StructDecl>(d) {
            var unsafe *h = cast<Declarations::StructDecl>(d)->first_decl()
            var unsafe *c = h
            while true {
                out.push(unsafe (c as unsafe *Decl))
                c = c->next_in_chain()
                if c == h {
                    break
                }
            }
        } else if isa<Declarations::UnionDecl>(d) {
            var unsafe *h = cast<Declarations::UnionDecl>(d)->first_decl()
            var unsafe *c = h
            while true {
                out.push(unsafe (c as unsafe *Decl))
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
    priv fn _requirement_name(self, rq: unsafe *Decl) -> string {
        var unsafe *m = dyn_cast<Declarations::FunctionDecl>(rq)
        if m != &null {
            return self._req_name(m)
        }

        return self.tu.decl_name(rq)
    }

    /// A member of `x` with the name of method requirement `m`, whatever
    /// its signature: an own or inherited member or an extension member,
    /// never the interface's own requirement. Null when there is none.
    priv fn _named_member(self,
                          x: unsafe *Type,
                          m: unsafe *Declarations::FunctionDecl) -> unsafe *Decl {
        var cands = cxx::std::vector<unsafe *Decl>()
        self.ml.lookup(x, self._name_of(m), unsafe &cands)
        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *f = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() || f->is_implicit {
                continue
            }

            if !self._owned_by_interface(cands[i]) {
                return cands[i]
            }
        }

        return &null
    }

    /// `x` declares an alias named as associated type `ta`.
    priv fn _declares_alias(self,
                            x:  unsafe *Type,
                            ta: unsafe *Declarations::TypeAliasDecl) -> bool {
        var        cands = cxx::std::vector<unsafe *Decl>()
        var unsafe *imms = self.sc->ctx->get_imm_table()
        self.ml.lookup(
            x,
            DeclName::ident(imms->intern_ident_copy(self.tu.decl_name(ta))),
            unsafe &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *a = dyn_cast<Declarations::TypeAliasDecl>(cands[i])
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
                       m:     unsafe *Declarations::FunctionDecl,
                       x:     unsafe *Type,
                       iface: unsafe *Type,
                       idecl: unsafe *Declarations::InterfaceDecl) -> string {
        var unsafe *ctx = NameLookup::ctx_of(unsafe (m as unsafe *Decl))
        var        s    = "pub "
        if m->abi == Declarations::AbiKind::Static {
            s += "static "
        }

        s += "fn " + self._req_name(m) + "("
        var k: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            var unsafe *p = m->params[i]
            if p == &null {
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

            var pn = ctx->get_spelling(p->name)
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
    priv fn _check_type(self, t: unsafe *Type, at: SourceRange, depth: u32) {
        if t == &null || depth > 16 {
            return
        }

        var unsafe *c = self._canon(t)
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
                self._check_type(cast<NullableType>(c)->inner, at, depth + 1)
            } case TypeKind::FixedArrayType {
                self._check_type(
                    cast<FixedArrayType>(c)->element,
                    at,
                    depth + 1,
                )
            } case TypeKind::RecordType {
                var unsafe *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    self._check_type(r->args[i], at, depth + 1)
                }

                // `L<i32>::P` uses L<i32>: its bounds hold, and it is homed.
                if r->outer != &null {
                    self._check_type(r->outer, at, depth + 1)
                }

                if r->decl == &null || !decl_is_instance(r->decl) {
                    return
                }

                var unsafe *e = self.sc->instances->entry_of(r->decl)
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
    priv fn _check_qualified(self, c: unsafe *CallExpr) {
        var unsafe *ch = dyn_cast<ChainExpr>(self.tu.strip_parens(c->callee))
        if ch == &null || ch->steps.size() == 0 {
            return
        }

        var unsafe *st = ch->steps.get(ch->steps.size() - 1)
        if st->access_kind != ChainExpr::AccessKind::ColonColon {
            return
        }

        var unsafe *f = dyn_cast<Declarations::FunctionDecl>(st->resolved_decl)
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

        var unsafe *a = c->args[ai as usize]
        if a == &null || a->type_ == &null {
            return
        }

        var unsafe *x = self._object(a->type_)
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
        var unsafe *home               = (f->semantic_dc)->owner_decl()
        var unsafe *idecl              = NameLookup::representative(home)
        var        iface: unsafe *Type = &null
        if c->witness_iface != &null {
            var d = Deduction(self.sc, &null)
            iface = d.declaring_instance(f, c->witness_iface)
        }

        if iface == &null {
            var empty = cxx::std::vector<unsafe *Type>()
            iface = self.sc->types->record(idecl, unsafe &empty)
        }

        var unsafe *row = self.conforms(x, iface)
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
    priv fn _check_copy_call(self, c: unsafe *CallExpr) {
        var unsafe *ch = dyn_cast<ChainExpr>(self.tu.strip_parens(c->callee))
        var unsafe *x  = self._lang_copy_receiver(ch)
        if x == &null {
            return
        }

        self._copy_callees.push(ch)
        var empty = cxx::std::vector<unsafe *Type>()
        var unsafe *iface = self.sc->types->record(
            NameLookup::representative(
                self.sc->well_known->get(WellKnownType::Copyable),
            ),
            unsafe &empty,
        )

        var unsafe *row = self.conforms(x, iface)
        if row == &null || !row->ok {
            self._report(c->range, &null, x, iface, row)
            c->poison()
            return
        }

        c->witness_row = row
    }

    /// The `x.copy` chains _check_copy_call saw as a call's callee: any
    /// other is the method named as a value.
    priv var _copy_callees: [unsafe *ChainExpr]

    /// `x.copy` with no call, x of a concrete type with no member `copy`:
    /// there is no method to name, only the copy constructor a call runs.
    /// A call is visited before its callee, so a callee is known by then.
    priv fn _check_copy_value(self, e: unsafe *Expr) {
        var unsafe *ch = dyn_cast<ChainExpr>(e)
        var unsafe *x  = self._lang_copy_receiver(ch)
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
            DiagID::SC001E,
            ch->range.start,
            f"'copy' on a '{xs}' is its copy constructor, which is not a value; call it, as 'x.copy()'",
        )

        b.first(ch->range)
        b.emit()
        ch->poison()
    }

    /// The concrete type of x in a chain `x.copy` / `p->copy` whose last
    /// step is bound to the Copyable lang item's `copy`; null for any other
    /// chain and for a dependent x, whose `copy` is a bound's.
    priv fn _lang_copy_receiver(self, ch: unsafe *ChainExpr) -> unsafe *Type {
        if ch == &null || ch->is_poisoned() || ch->steps.size() == 0 {
            return &null
        }

        var        k   = ch->steps.size()
        var unsafe *st = ch->steps.get(k - 1)
        if st->access_kind == ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var unsafe *f = dyn_cast<Declarations::FunctionDecl>(st->resolved_decl)
        if f == &null || !f->is_method() || !self._owned_by_interface(f) {
            return &null
        }

        if !self._is_lang(
            (f->semantic_dc)->owner_decl(),
            WellKnownType::Copyable,
        ) {
            return &null
        }

        var unsafe *rt = if (k == 1) => (if (ch->base != &null) => (ch->base->type_) else => &null)
                         else => ch->steps.get(k - 2)->resolved_type
        if rt == &null {
            return &null
        }

        var unsafe *x = self._object(rt)
        if x != &null && st->access_kind == ChainExpr::AccessKind::Arrow {
            x = self._object(self.tu.pointee(x))
        }

        if x == &null
            || isa<GenericParamType>(x)
            || isa<AssocType>(x)
            || x->is_dependent()
            || x->is_instantiation_dependent() {
            return &null
        }

        return x
    }

    /// `I<A>::m(c, ...)` with c a bounded parameter: the bound the call goes
    /// through is the one whose `m` is the qualifier's. With `C impl
    /// Container<i32> + Container<bool>`, `Container<bool>::get(c, 0)` is
    /// the second, and the call keeps it (CallExpr::witness_iface) for
    /// ExtensionLowering. No such bound is an error here: the first bound
    /// with an `m` would type, and spell a witness the call did not name.
    priv fn _qualified_bound(self,
                             c: unsafe *CallExpr,
                             g: unsafe *GenericParamType,
                             f: unsafe *Declarations::FunctionDecl) {
        if c->witness_iface == &null {
            return
        }

        var        d     = Deduction(self.sc, &null)
        var unsafe *want = d.declaring_instance(f, c->witness_iface)
        if want == &null {
            return
        }

        var it = self.sc->bounds.find(g->owner as usize as u64)
        if it != self.sc->bounds.end() {
            var *_set = &it->second
            for var i: usize = 0; i < _set->impl_constraints.size(); ++i {
                var unsafe *b  = _set->impl_constraints[i]
                var unsafe *id = dyn_cast<NamedIdentExpr>(b->lhs)
                if id == &null {
                    continue
                }

                var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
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

                if b->rhs == &null || b->rhs->canonical == &null {
                    continue
                }

                var unsafe *t = canon_unqual(b->rhs->canonical)
                if d.declaring_instance(f, t) == want {
                    c->witness_iface = t
                    return
                }
            }
        }

        var xs = self.tu.str(unsafe (g as unsafe *Type))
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
    priv fn _object(self, t: unsafe *Type) -> unsafe *Type {
        var unsafe *c = self._canon(t)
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

    /// The last range the visitor passed: where a use with no range of its
    /// own (a canonical reached without a written node) is checked when no
    /// written use of the instance follows, instead of not at all (D4).
    priv var _cur_at: SourceRange = SourceRange::invalid()
    /// Roots whose chain already reported the depth limit: one error per
    /// use, however many branches of its chain run past it.
    priv var _too_deep: [unsafe *InstanceEntry]
    priv var _indexed:  bool                    = false
    /// Instances first met with no range, and the range the visitor was
    /// under: checked there if no written use came by the end of the TU.
    priv var _rangeless:    [unsafe *InstanceEntry]
    priv var _rangeless_at: [SourceRange]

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
    priv fn _check_fn_value(self, e: unsafe *Expr) {
        if e->type_ == &null
            || e->type_->canonical == &null
            || canon_unqual(e->type_->canonical)->kind != TypeKind::FunctionPointerType {
            return
        }

        var d:  unsafe *Decl                              = &null
        var gl: unsafe *FrozenList<ChainType::GenericArg> = &null
        if e->kind == ExprKind::NamedIdentExpr {
            var unsafe *name = cast<NamedIdentExpr>(e)
            d  = name->resolved_decl
            gl = unsafe &name->generic_args
            if d == &null && name->candidate_cell != &null && name->candidate_cell->size() == 1 {
                d = name->candidate_cell->get(0)
            }
        } else if e->kind == ExprKind::ChainExpr {
            // `m::pick<i32>`: ChainBinding binds the last step, as one decl
            // or as a one-candidate cell.
            var unsafe *ch = cast<ChainExpr>(e)
            if ch->steps.size() == 0 {
                return
            }

            var unsafe *st = ch->steps.get(ch->steps.size() - 1)
            d  = st->resolved_decl
            gl = unsafe &st->generic_args
            if d == &null && st->candidate_cell != &null && st->candidate_cell->size() == 1 {
                d = st->candidate_cell->get(0)
            }

            if d == &null && st->name != &null {
                d = st->name->resolved_decl
            }
        }

        if d == &null || gl == &null || gl->size() == 0 || !isa<Declarations::FunctionDecl>(d) {
            return
        }

        var unsafe *f = cast<Declarations::FunctionDecl>(d)
        if f->is_method() || f->generic_params.size() != gl->size() {
            return
        }

        var args = cxx::std::vector<unsafe *Type>()
        for var i: usize = 0; i < gl->size(); ++i {
            var unsafe *ga = gl->get(i)
            if ga->ty == &null || ga->ty->canonical == &null {
                return
            }

            var unsafe *t = ga->ty->canonical
            if t->is_dependent() || t->is_instantiation_dependent() {
                return // a generic body's `pick<T>`: its own instances bind T.
            }

            args.push_back(t)
        }

        var unsafe *rep = NameLookup::representative(unsafe (f as unsafe *Decl))
        var unsafe *ie  = GenericArgs::instance(self.sc, rep, unsafe &args)

        self._check_instance(ie, e->range)
    }

    priv fn _check_instance(self, e: unsafe *InstanceEntry, site: SourceRange) {
        if e == &null {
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
    priv fn _check_bounds(self, e: unsafe *InstanceEntry) -> bool {
        self._check_selection(e)
        self._check_dynamic_layout(e)
        var rows = cxx::std::vector<unsafe *ConformanceRow>()
        var ok   = self._bound_rows(e, e->use_at, e, unsafe &rows)
        if !ok {
            rows.clear()
            self.sc->instances->set_checked(e)
            self.sc->instances->mark_failed(e)
        }

        self.sc->instances->add_rows(e, unsafe &rows)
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
    priv fn _check_reuse(self, e: unsafe *InstanceEntry) {
        if e == &null || e->primary == &null || !e->use_at.start.is_valid() {
            return
        }

        var unsafe *prim = e->primary
        if isa<Declarations::FunctionDecl>(prim) {
            var unsafe *h = self._reuse_home(
                cast<Declarations::FunctionDecl>(prim),
            )

            if h->move_reuse_site.size() == 0 && h->binder_write_site.size() == 0 {
                return
            }

            var d = Deduction(self.sc, &null)
            self._bind_instance(&d, e, prim)
            self._bind_pack(&d, e, prim)
            self._reuse_in(e, h, &d, prim)
            return
        }

        if e->decl == &null {
            return
        }

        var        ms  = self._methods_of(prim)
        var unsafe *rt = self.sc->types->record(e->decl, unsafe &e->args)
        for var k: usize = 0; k < ms.size(); ++k {
            if ms[k] == &null {
                continue
            }

            var unsafe *h = self._reuse_home(ms[k])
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
            if self._requires_false_at(ms[k], unsafe &d) {
                continue
            }

            self._reuse_in(e, h, &d, &null)
        }
    }

    /// Whether record instance `rt` has no member `m`: its `requires`
    /// is known false there, a value predicate or an `impl` conjunct. C++
    /// drops such a member (Speller::member_requires), so what its body
    /// uses is no use of the instance.
    priv fn _dropped_at(self, m: unsafe *Declarations::FunctionDecl, rt: unsafe *Type) -> bool {
        if rt == &null || m->requires_clause == &null || m->generic_params.size() > 0 {
            return false
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(rt)
        if self._requires_false_at(m, unsafe &d) {
            return true
        }

        return self._impl_blocker(m, rt, unsafe &d).bound != &null
    }

    /// True when one of `f`'s `requires` value predicates is known false
    /// under `d`; an undecidable one does not count.
    priv fn _requires_false_at(self,
                               f: unsafe *Declarations::FunctionDecl,
                               d: unsafe *Deduction) -> bool {
        return self._requires_blocker(f, d).known
    }

    /// Method `f` has a `requires` clause that is decidably false for the
    /// concrete record `x`, or a `P impl I` in it that `x`'s argument
    /// does not meet: the instance has no such member.
    priv fn _dropped_from(self, f: unsafe *Declarations::FunctionDecl, x: unsafe *Type) -> bool {
        if f->requires_clause == &null || f->generic_params.size() > 0 || !f->is_method() {
            return false
        }

        var unsafe *c = canon_unqual(x)
        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return false
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(c)
        if self._requires_blocker(f, unsafe &d).known {
            return true
        }

        return self._impl_blocker(f, c, unsafe &d).bound != &null
    }

    /// _requires_false_at, and the type whose missing copy (or move) made
    /// the clause false, when one predicate names it.
    priv fn _requires_blocker(self,
                              f: unsafe *Declarations::FunctionDecl,
                              d: unsafe *Deduction) -> PredFalse {
        var out = PredFalse{}
        if f->requires_clause == &null || f->generic_params.size() > 0 {
            return out
        }

        var vps: [unsafe *Expr]
        self._value_preds(f->requires_clause, unsafe &vps)
        for var i: usize = 0; i < vps.size(); ++i {
            out = self._pred_false(vps[i], d, 0)
            if out.known {
                return out
            }
        }

        return out
    }

    /// Value predicate `p` known false under `d`. Beyond _vp: the
    /// transfer facts (_transfer_pred_false), and a disjunction of false
    /// sides, which is how a container's copy guards its recursive case
    /// (`(!__builtin_is_complete<T>()) || __builtin_is_constructible<T,
    /// const T>()`, vector.k): at a concrete, complete T the first side is
    /// false and the second decides.
    priv fn _pred_false(self, p: unsafe *Expr, d: unsafe *Deduction, depth: u32) -> PredFalse {
        var out = PredFalse{}
        if p == &null || depth > 64 {
            return out
        }

        var v = self._vp(p, d, 0)
        if v.known && v.v == 0 {
            out.known = true
            return out
        }

        var unsafe *x = self.tu.strip_parens(p)
        var unsafe *t = self._transfer_pred_false(x, d)
        if t != &null {
            out.known   = true
            out.blocker = t
            return out
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(x)
        if b != &null
            && (b->op_token.kind == TokenKind::OpPipePipe || b->op_token.kind == TokenKind::KwOr) {
            var l = self._pred_false(b->lhs, d, depth + 1)
            if !l.known {
                return out
            }

            var r = self._pred_false(b->rhs, d, depth + 1)
            if r.known && r.blocker == &null {
                r.blocker = l.blocker
            }

            return r
        }

        var unsafe *u = dyn_cast<UnaryOperatorExpr>(x)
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
    priv fn _complete_pred_true(self, p: unsafe *Expr, d: unsafe *Deduction) -> bool {
        var unsafe *c = dyn_cast<CallExpr>(self.tu.strip_parens(p))
        if c == &null || c->args.size() != 0 {
            return false
        }

        var unsafe *callee = callee_decl(c)
        if callee == &null || self.tu.decl_name(callee) != "__builtin_is_complete" {
            return false
        }

        var unsafe *ni = dyn_cast<NamedIdentExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ni == &null || ni->generic_args.size() != 1 {
            return false
        }

        var unsafe *t = self._subst(ni->generic_args.get(0)->ty, d)
        if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
            return false
        }

        var unsafe *rd = self.tu.record_decl(canon_unqual(t))
        return rd != &null && !decl_is_imported(NameLookup::representative(rd))
    }

    /// The `@copy` constructor record type `rt`'s declaration declares,
    /// when its `requires` is known false at `rt`, and the type argument
    /// whose copy it needed: C++ drops that constructor from the instance
    /// (Speller::member_requires), so the instance has no copy although
    /// ClassLifecycle, reading the declaration, calls it COPY (`[Mv]`).
    /// MoveCheck asks at each copy of an lvalue.
    pub fn dropped_copy(self, rt: unsafe *Type) -> DroppedCopy {
        var        out = DroppedCopy{}
        var unsafe *c  = canon_unqual(rt)
        if c == &null
            || !isa<RecordType>(c)
            || c->is_dependent()
            || c->is_instantiation_dependent() {
            return out
        }

        var unsafe *rd = self.tu.record_decl(c)
        if rd == &null || decl_is_imported(NameLookup::representative(rd)) {
            return out
        }

        var ms = self._methods_of(
            NameLookup::representative(self.tu.pattern_of(rd)),
        )

        for var k: usize = 0; k < ms.size(); ++k {
            var unsafe *m = ms[k]
            if m == &null
                || m->transfer != Declarations::TransferKind::Copy
                || m->requires_clause == &null
                || m->body_kind == Declarations::FnBodyKind::Delete {
                continue
            }

            var d = Deduction(self.sc, &null)
            d.bind_from_record(c)
            var why = self._requires_blocker(m, unsafe &d)
            if why.known {
                out.ctor    = m
                out.element = why.blocker
                return out
            }

            var ib = self._impl_blocker(m, c, unsafe &d)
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
    priv fn _transfer_pred_false(self, p: unsafe *Expr, d: unsafe *Deduction) -> unsafe *Type {
        var unsafe *c = dyn_cast<CallExpr>(self.tu.strip_parens(p))
        if c == &null || c->args.size() != 0 {
            return &null
        }

        var unsafe *callee = callee_decl(c)
        if callee == &null || self.tu.decl_name(callee) != "__builtin_is_constructible" {
            return &null
        }

        var unsafe *ni = dyn_cast<NamedIdentExpr>(
            self.tu.strip_parens(c->callee),
        )

        if ni == &null || ni->generic_args.size() != 2 {
            return &null
        }

        var unsafe *a0 = ni->generic_args.get(0)->ty
        var unsafe *a1 = ni->generic_args.get(1)->ty
        var unsafe *t0 = self._subst(a0, d)
        var unsafe *t1 = self._subst(a1, d)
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

    priv fn _reuse_home(self,
                        f: unsafe *Declarations::FunctionDecl) -> unsafe *Declarations::FunctionDecl {
        var unsafe *d = f->definition()
        return if (d != &null) => (d) else => f
    }

    /// `h`'s demoted transfers at instance `e` (`d` its bindings;
    /// `prim` the generic function, whose pack's elements are `e`'s
    /// trailing arguments, or null for a record's method).
    priv fn _reuse_in(self,
                      e:    unsafe *InstanceEntry,
                      h:    unsafe *Declarations::FunctionDecl,
                      d:    *Deduction,
                      prim: unsafe *Decl) {
        self._binder_writes_in(e, h, d)
        for var i: usize = 0; i < h->move_reuse_site.size() && i < h->move_reuse_read.size(); ++i {
            var unsafe *site = h->move_reuse_site[i]
            var unsafe *read = h->move_reuse_read[i]
            if site == &null || read == &null {
                continue
            }

            var bad: unsafe *Type = &null
            var elem              = self._is_pack_element(site, prim)
            if isa<PackExpansionExpr>(site) {
                bad = self._reuse_pack_element(
                    e,
                    cast<PackExpansionExpr>(site),
                    prim,
                )
            } else if elem {
                bad = self._uncopyable_pack_arg(e, prim)
            } else if site->type_ != &null {
                var unsafe *t = d->substitute(canon_unqual(site->type_))
                if t != &null && !t->is_dependent() && !t->is_instantiation_dependent() {
                    // A copy C++ drops from the instance (`[Mv]`) is no copy:
                    // the instance moves where it must (MoveCheck::_instance_move).
                    if lifecycle_of(self.sc)->facts_of_type(t).copyable == LifecycleTri::No
                        || self.dropped_copy(t).ctor != &null {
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
            if read == site && prim == &null {
                continue
            }

            if read == site {
                var cn  = self.sc->ctx->get_spelling(site->range)
                var cts = self.tu.str(bad)
                var cin = self._inst_name(e)
                var why = if (elem) => (f"'{cn}' is an element of a pack, which a transfer copies")
                          else => (f"'{cn}' is const, so the transfer cannot move it")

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

                self.chain_notes(unsafe &cb, e)
                cb.emit()
                continue
            }

            // The storage moved from, as written at the transfer (`*p`); a
            // pack's site is its expansion, so its read names the pack.
            var nm = self.sc->ctx->get_spelling(
                if (isa<PackExpansionExpr>(site)) => (read->range) else => site->range,
            )

            var ts   = self.tu.str(bad)
            var inst = self._inst_name(e)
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

            self.chain_notes(unsafe &b, e)
            b.emit()
        }
    }

    /// `h`'s writes to a plain binder whose mode the instance decides
    /// (FunctionDecl::binder_write_site): at instance `e`, whose binder type
    /// cannot be copied, the binder borrows its element read-only
    /// (control-flow.mdx, Loop binders), and each write is refused here
    /// rather than left to clang as a write through `const T&`.
    priv fn _binder_writes_in(self,
                              e: unsafe *InstanceEntry,
                              h: unsafe *Declarations::FunctionDecl,
                              d: *Deduction) {
        for var i: usize = 0; i < h->binder_write_site.size() && i < h->binder_write_of.size(); ++i {
            var unsafe *site = h->binder_write_site[i]
            var unsafe *vd = dyn_cast<Declarations::VariableDecl>(
                h->binder_write_of[i],
            )

            if site == &null || vd == &null || vd->type_ == &null {
                continue
            }

            var unsafe *t = d->substitute(canon_unqual(vd->type_))
            if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
                continue
            }

            if lifecycle_of(self.sc)->facts_of_type(t).copyable != LifecycleTri::No
                && self.dropped_copy(t).ctor == &null {
                continue
            }

            var nm   = self.sc->ctx->get_spelling(vd->name)
            var ts   = self.tu.str(canon_unqual(t))
            var inst = self._inst_name(e)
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
                f"the binder '{nm}' copies its element where its type can be copied and borrows it, read-only, where it cannot; bind a local to change a copy, or bind '*{nm}' in a 'for' to change the element in place",
            )->child_first(vd->name.range)

            self.chain_notes(unsafe &b, e)
            b.emit()
        }
    }

    /// The first element of the pack `x` expands that cannot be copied
    /// at instance `e`, or null. Only a pack parameter of `prim`'s own
    /// (`...xs: T`, its one trailing variadic): its elements are `e`'s
    /// arguments from the type pack's position on (instance args are flat).
    priv fn _reuse_pack_element(self,
                                e:    unsafe *InstanceEntry,
                                x:    unsafe *PackExpansionExpr,
                                prim: unsafe *Decl) -> unsafe *Type {
        if prim == &null {
            return &null
        }

        var unsafe *opd = self.tu.strip_parens(x->operand)
        if opd == &null || !isa<NamedIdentExpr>(opd) {
            return &null
        }

        var unsafe *pd = dyn_cast<Declarations::ParamDecl>(
            cast<NamedIdentExpr>(opd)->resolved_decl,
        )

        if pd == &null || !pd->is_pack {
            return &null
        }

        return self._uncopyable_pack_arg(e, prim)
    }

    /// The position in an instance's arguments of generic function
    /// `prim`'s type pack (after an extension's own parameters), or
    /// usize(-1) when it has none.
    priv fn _pack_arg_start(self, prim: unsafe *Decl) -> usize {
        var gps = decl_generic_params(prim)
        var k   = usize::MAX
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i] != &null && gps[i]->is_pack {
                k = i
            }
        }

        if k == usize::MAX {
            return k
        }

        var unsafe *xd = decl_extension_of(prim)
        if xd != &null {
            k += decl_generic_params(unsafe (xd as unsafe *Decl)).size()
        }

        return k
    }

    /// `prim`'s type pack bound in `d` to its elements at instance `e`, so
    /// a type that expands it (`Outcome<i32, E...>`) substitutes.
    /// _bind_instance binds the pack's parameter as one type, which is
    /// left as it is: this adds the pack row beside it.
    priv fn _bind_pack(self, d: *Deduction, e: unsafe *InstanceEntry, prim: unsafe *Decl) {
        var k = self._pack_arg_start(prim)
        if k == usize::MAX {
            return
        }

        var        gps = decl_generic_params(prim)
        var unsafe *pr = NameLookup::representative(prim)
        for var i: usize = 0; i < gps.size(); ++i {
            if gps[i] == &null || !gps[i]->is_pack {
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
    priv fn _is_pack_element(self, site: unsafe *Expr, prim: unsafe *Decl) -> bool {
        if prim == &null || site->type_ == &null {
            return false
        }

        var unsafe *g = dyn_cast<GenericParamType>(canon_unqual(site->type_))
        return g != &null
            && g->is_pack
            && NameLookup::representative(g->owner) == NameLookup::representative(
                prim,
            )
    }

    /// The first element of generic function `prim`'s type pack that
    /// cannot be copied at instance `e`, or null. Its elements are `e`'s
    /// arguments from the pack's position on (instance args are flat).
    priv fn _uncopyable_pack_arg(self,
                                 e:    unsafe *InstanceEntry,
                                 prim: unsafe *Decl) -> unsafe *Type {
        var k = self._pack_arg_start(prim)
        if k == usize::MAX {
            return &null
        }

        for var j: usize = k; j < e->args.size(); ++j {
            var unsafe *a = e->args[j]
            if a == &null || a->is_dependent() {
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
    priv var _rechecked: [unsafe *InstanceEntry]
    priv fn _recheck(self, e: unsafe *InstanceEntry, site: SourceRange) {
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
        var rows = cxx::std::vector<unsafe *ConformanceRow>()
        if self._bound_rows(e, at, &null, unsafe &rows) {
            self.sc->instances->add_rows(e, unsafe &rows)
        }
    }

    /// `e`'s rows from its primary's `impl` bounds as this TU sees them,
    /// appended to `rows`; a bound not met is reported at `at`, with
    /// `chain`'s instantiation chain when non-null. False when one was not.
    priv fn _bound_rows(self,
                        e:     unsafe *InstanceEntry,
                        at:    SourceRange,
                        chain: unsafe *InstanceEntry,
                        rows:  unsafe *cxx::std::vector<unsafe *ConformanceRow>) -> bool {
        var unsafe *prim = e->primary
        var        ok    = true
        if prim != &null {
            var unsafe *req = decl_requires_clause(prim)
            var bounds: [unsafe *ConstraintExpr]
            self._impl_bounds(req, unsafe &bounds)
            for var i: usize = 0; i < bounds.size(); ++i {
                var unsafe *b  = bounds[i]
                var unsafe *gp = self._param_named(b, prim)
                if gp == &null || gp->is_pack {
                    continue
                }

                var unsafe *x     = self._arg_of(e, prim, gp)
                var unsafe *iface = self._bound_iface(b, prim, e)
                if x == &null || iface == &null {
                    continue
                }

                var unsafe *row = self.conforms(x, iface)
                if row == &null || !row->ok {
                    self._report(at, b, x, iface, row, chain)
                    ok = false
                    continue
                }

                if !self._push_closure(row, x, &*rows, at, b) {
                    ok = false
                }
            }

            if !self._extension_rows(e, prim, at, chain, rows) {
                ok = false
            }

            // `X derives B`: the argument is B or reaches it. Checked
            // because the bound is what makes a CRTP
            // base's `&self as *X` a static_cast (CastTyping 3b), and a
            // class naming `Mixin<Other>` would otherwise compile to a cast
            // clang rejects inside the base.
            var ds: [unsafe *ConstraintExpr]
            self._derives_bounds(req, unsafe &ds)
            for var i: usize = 0; i < ds.size(); ++i {
                var unsafe *b  = ds[i]
                var unsafe *gp = self._param_named(b, prim)
                if gp == &null || gp->is_pack {
                    continue
                }

                var unsafe *x    = self._arg_of(e, prim, gp)
                var unsafe *base = self._bound_iface(b, prim, e)
                if x == &null || base == &null || x->is_dependent() || base->is_dependent() {
                    continue
                }

                if !isa<RecordType>(canon_unqual(base)) {
                    continue
                }

                if Substitution(self.sc).derives_from(x, base) {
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
                    self.chain_notes(unsafe &bd, chain)
                }

                bd.emit()
                ok = false
            }

            if !self._kind_bounds_ok(e, prim, at, chain) {
                ok = false
            }

            if ok && !self._value_preds_ok(e, prim, at, chain) {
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
                         e:     unsafe *InstanceEntry,
                         prim:  unsafe *Decl,
                         at:    SourceRange,
                         chain: unsafe *InstanceEntry) -> bool {
        if e->args.size() != 1 || isa<Declarations::FunctionDecl>(prim) || !decl_is_imported(prim) {
            return true
        }

        if !LowerTargets::is_cxx_std_hash(decl_cxx_spelling(prim)) {
            return true
        }

        var unsafe *k = e->args[0]
        if k == &null || k->is_dependent() || k->is_instantiation_dependent() {
            return true
        }

        var unsafe *x = self._canon(k)
        if x == &null || !isa<RecordType>(x) {
            return true
        }

        var unsafe *xd = cast<RecordType>(x)->decl
        if xd == &null || decl_is_imported(NameLookup::representative(xd)) {
            return true
        }

        var unsafe *hd = self.sc->well_known->get(WellKnownType::Hash)
        if hd == &null {
            return true
        }

        var empty = cxx::std::vector<unsafe *Type>()
        var unsafe *iface = self.sc->types->record(
            NameLookup::representative(hd),
            unsafe &empty,
        )

        var unsafe *row = self.conforms(x, iface)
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
                            e:     unsafe *InstanceEntry,
                            prim:  unsafe *Decl,
                            at:    SourceRange,
                            chain: unsafe *InstanceEntry,
                            rows:  unsafe *cxx::std::vector<unsafe *ConformanceRow>) -> bool {
        var unsafe *xd = decl_extension_of(prim)
        if xd == &null {
            return true
        }

        var        ok                               = true
        var unsafe *xdd                             = unsafe (xd as unsafe *Decl)
        var        bounds: [unsafe *ConstraintExpr]
        self._impl_bounds(decl_requires_clause(xdd), unsafe &bounds)
        for var i: usize = 0; i < bounds.size(); ++i {
            var unsafe *b  = bounds[i]
            var unsafe *gp = self._param_named(b, xdd)
            if gp != &null && gp->is_pack {
                continue
            }

            // `requires S::Item impl I`: the associated type at e's
            // arguments, whose row the instance needs as much as a
            // parameter's (a primitive's Copyable witness is emitted only
            // where a row names it).
            var unsafe *x = if (gp != &null) => (self._arg_of(e, prim, gp))
                            else => self._assoc_bound_arg(b, xdd, e)
            var unsafe *iface = self._bound_iface(b, xdd, e)
            if x == &null || iface == &null || x->is_dependent() || iface->is_dependent() {
                continue
            }

            var unsafe *row = self.conforms(x, iface)
            if row == &null || !row->ok {
                self._report(at, b, x, iface, row, chain)
                ok = false
                continue
            }

            if !self._push_closure(row, x, &*rows, at, b) {
                ok = false
            }
        }

        return ok
    }

    /// The value predicates of `prim`'s `requires` (every conjunct that is
    /// not a top-level `T impl I` / `T derives B`, which the rows above
    /// check) at instance `e`: one known false is SC300E at `at`, naming
    /// the conjunct and why. A predicate the evaluator cannot decide (a
    /// struct's `sizeof`, an `eval fn`) is left to the emitted C++.
    priv fn _value_preds_ok(self,
                            e:     unsafe *InstanceEntry,
                            prim:  unsafe *Decl,
                            at:    SourceRange,
                            chain: unsafe *InstanceEntry) -> bool {
        var unsafe *req = decl_requires_clause(prim)
        if req == &null {
            return true
        }

        var d = Deduction(self.sc, &null)
        self._bind_instance(&d, e, prim)
        var vps: [unsafe *Expr]
        self._value_preds(req, unsafe &vps)
        for var i: usize = 0; i < vps.size(); ++i {
            if !self._pred_false(vps[i], unsafe &d, 0).known {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC300E,
                at.start,
                f"'{self._inst_name(e)}' cannot be used: its 'requires' clause does not hold",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC300N),
                vps[i]->range.start,
                self._why_false(
                    vps[i],
                    unsafe &d,
                    0,
                    self._bindings_text(prim, unsafe &d),
                ),
            )->child_first(vps[i]->range)

            if chain != &null {
                self.chain_notes(unsafe &b, chain)
            }

            b.emit()
            return false
        }

        return true
    }

    /// # a whole `requires` clause under a deduction

    /// The first conjunct of `f`'s `requires` known false under `d`, top-
    /// level conformances included, and why; `known` false when every
    /// conjunct holds or cannot be decided. OverloadResolution asks it of
    /// each viable generic candidate: a known-false clause makes the
    /// candidate not viable.
    pub fn clause_false(self,
                        f: unsafe *Declarations::FunctionDecl,
                        d: unsafe *Deduction) -> ClauseFalse {
        if f == &null {
            return ClauseFalse{}
        }

        return self._first_false(f, self._clause_of(f), d)
    }

    /// clause_false for the clause of the extension `f` is a member of
    /// (`extend <T impl I> Box<T>`, `extend <T> Box<T> requires ...`): its
    /// bounds are the candidate's as well, on the receiver's arguments.
    pub fn extension_clause_false(self,
                                  f: unsafe *Declarations::FunctionDecl,
                                  d: unsafe *Deduction) -> ClauseFalse {
        var unsafe *x = self._ext_clause_of(f)
        if x == &null {
            return ClauseFalse{}
        }

        return self._first_false(f, x, d)
    }

    /// The clause of the extension `f` is a member of, or null: no
    /// extension, or one with no bound.
    priv fn _ext_clause_of(self, f: unsafe *Declarations::FunctionDecl) -> unsafe *Expr {
        if f == &null {
            return &null
        }

        var unsafe *ext = decl_extension_of(unsafe (f as unsafe *Decl))
        if ext == &null {
            return &null
        }

        return decl_requires_clause(unsafe (ext as unsafe *Decl))
    }

    /// The first conjunct of `req` known false under `d` (clause_false).
    priv fn _first_false(self,
                         f:   unsafe *Declarations::FunctionDecl,
                         req: unsafe *Expr,
                         d:   unsafe *Deduction) -> ClauseFalse {
        var out = ClauseFalse{}
        var cs  = cxx::std::vector<unsafe *Expr>()
        conjuncts(req, unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var unsafe *c = cs[i]
            var        no = false
            if isa<ConstraintExpr>(c) {
                var v = self._constraint_vp(cast<ConstraintExpr>(c), d)
                no = v.known && v.v == 0
            } else {
                no = self._pred_false(c, d, 0).known
            }

            if no {
                out.known = true
                out.part  = c
                out.why = self._why_false(
                    c,
                    d,
                    0,
                    self._bindings_text(unsafe (f as unsafe *Decl), d),
                )

                return out
            }
        }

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
                            a: unsafe *Declarations::FunctionDecl,
                            b: unsafe *Declarations::FunctionDecl) -> bool {
        var        atoms: [ClauseAtom]
        var unsafe *ra                 = self._clause_of(a)
        var unsafe *rb                 = self._clause_of(b)
        var unsafe *xa                 = self._ext_clause_of(a)
        var unsafe *xb                 = self._ext_clause_of(b)
        if !self._in_cxx_head(ra, 0)
            || !self._in_cxx_head(rb, 0)
            || !self._in_cxx_head(xa, 0)
            || !self._in_cxx_head(xb, 0) {
            return false
        }

        return self._at_least_as_constrained(
            a,
            ra,
            xa,
            b,
            rb,
            xb,
            unsafe &atoms,
        )
            && !self._at_least_as_constrained(
                b,
                rb,
                xb,
                a,
                ra,
                xa,
                unsafe &atoms,
            )
    }

    /// Clause `e` is made only of what the emitted C++ template head
    /// carries (Speller::requires_clause, Speller::fn_preds_in_head):
    /// conformances to a concrete interface, which are concepts there, and
    /// value predicates over literals, value parameters, `sizeof` and
    /// `alignof`, under `!` `-` `~`, builtin arithmetic, comparisons, `&&`
    /// and `||`. A `derives` test is not in the head, and neither is a call
    /// or a trait test this does not know to spell, so two overloads told
    /// apart only by one are one C++ template: ordering them in Kairo would
    /// accept what clang rejects, and they stay ambiguous. Null holds.
    priv fn _in_cxx_head(self, e0: unsafe *Expr, depth: u32) -> bool {
        var unsafe *e = self.tu.strip_parens(e0)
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

        var unsafe *ce = dyn_cast<ConstraintExpr>(e)
        if ce != &null {
            if ce->is_derives() || ce->rhs == &null || ce->rhs->canonical == &null {
                return false
            }

            return self._iface_decl(canon_unqual(ce->rhs->canonical)) != &null
        }

        var unsafe *id = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            return gp != &null && gp->is_const_param
        }

        var unsafe *u = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            var k = u->op_token.kind
            if u->resolved_op != &null
                || !(k == TokenKind::OpExclaim
                    || k == TokenKind::KwNot
                    || k == TokenKind::OpMinus
                    || k == TokenKind::OpTilde) {
                return false
            }

            return self._in_cxx_head(u->operand, depth + 1)
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            if b->resolved_op != &null || !ConformanceChecking::_head_binary_op(b->op_token.kind) {
                return false
            }

            return self._in_cxx_head(b->lhs, depth + 1) && self._in_cxx_head(b->rhs, depth + 1)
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
    priv fn _clause_of(self, f: unsafe *Declarations::FunctionDecl) -> unsafe *Expr {
        if f == &null {
            return &null
        }

        if f->requires_clause != &null {
            return f->requires_clause
        }

        return decl_requires_clause(
            NameLookup::representative(unsafe (f as unsafe *Decl)),
        )
    }

    /// P subsumes Q ([temp.constr.order]/1) when every clause of P's
    /// disjunctive normal form shares an atom with every clause of Q's
    /// conjunctive normal form. A normal form past CLAUSE_NORMAL_MAX clauses
    /// subsumes nothing, so an ordering never rests on a truncated form.
    /// A candidate's constraints are its own clause (`ra`, `rb`) and its
    /// extension's (`xa`, `xb`), which its C++ head carries as one.
    priv fn _at_least_as_constrained(self,
                                     a:     unsafe *Declarations::FunctionDecl,
                                     ra:    unsafe *Expr,
                                     xa:    unsafe *Expr,
                                     b:     unsafe *Declarations::FunctionDecl,
                                     rb:    unsafe *Expr,
                                     xb:    unsafe *Expr,
                                     atoms: unsafe *[ClauseAtom]) -> bool {
        if rb == &null && xb == &null {
            return true
        }

        if ra == &null && xa == &null {
            return false
        }

        var p: [[u32]]
        var q: [[u32]]
        if !self._normal_form_of(a, ra, xa, true, unsafe &p, atoms)
            || !self._normal_form_of(b, rb, xb, false, unsafe &q, atoms) {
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
                         f:     unsafe *Declarations::FunctionDecl,
                         e0:    unsafe *Expr,
                         dnf:   bool,
                         out:   unsafe *[[u32]],
                         atoms: unsafe *[ClauseAtom],
                         depth: u32) -> bool {
        var unsafe *e = self.tu.strip_parens(e0)
        if e == &null || depth > 64 {
            return false
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            var k      = b->op_token.kind
            var is_and = k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd
            var is_or  = k == TokenKind::OpPipePipe || k == TokenKind::KwOr
            if is_and || is_or {
                var l: [[u32]]
                var r: [[u32]]
                if !self._normal_form(
                    f,
                    b->lhs,
                    dnf,
                    unsafe &l,
                    atoms,
                    depth + 1,
                )
                    || !self._normal_form(
                        f,
                        b->rhs,
                        dnf,
                        unsafe &r,
                        atoms,
                        depth + 1,
                    ) {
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
                            f:     unsafe *Declarations::FunctionDecl,
                            r:     unsafe *Expr,
                            x:     unsafe *Expr,
                            dnf:   bool,
                            out:   unsafe *[[u32]],
                            atoms: unsafe *[ClauseAtom]) -> bool {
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
        if !self._normal_form(f, r, dnf, unsafe &l, atoms, 0)
            || !self._normal_form(f, x, dnf, unsafe &m, atoms, 0) {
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
    priv fn _atom_id(self,
                     f:     unsafe *Declarations::FunctionDecl,
                     e:     unsafe *Expr,
                     atoms: unsafe *[ClauseAtom]) -> u32 {
        var a = ClauseAtom{}
        a.expr = e
        var unsafe *ce = dyn_cast<ConstraintExpr>(e)
        if ce != &null && !ce->is_derives() && ce->rhs != &null && ce->rhs->canonical != &null {
            var unsafe *rhs = canon_unqual(ce->rhs->canonical)
            var unsafe *id = dyn_cast<NamedIdentExpr>(
                self.tu.strip_parens(ce->lhs),
            )

            var unsafe *gp = if (id != &null) => (dyn_cast<Declarations::GenericParamDecl>(
                                 id->resolved_decl,
                             ))
                             else => &null
            if gp != &null
                && !gp->is_pack
                && gp->owner != &null
                && rhs != &null
                && !rhs->is_dependent()
                && self._iface_decl(rhs) != &null {
                a.expr  = &null
                a.iface = rhs
                var unsafe *ext = decl_extension_of(unsafe (f as unsafe *Decl))
                if NameLookup::representative(gp->owner) == NameLookup::representative(
                    unsafe (f as unsafe *Decl),
                ) {
                    a.param = gp->index
                } else if ext != &null
                    && NameLookup::representative(gp->owner) == NameLookup::representative(
                        unsafe (ext as unsafe *Decl),
                    ) {
                    // An extension's parameters lead its members' C++ heads,
                    // so two extensions of one record name the same
                    // template parameter by position.
                    a.param = EXT_PARAM_BASE + gp->index
                } else {
                    a.gp = unsafe (gp as unsafe *Decl)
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

            if o->iface == a.iface && o->gp == a.gp && o->param == a.param {
                return i as u32
            }
        }

        atoms->push(a)
        return (atoms->size() - 1) as u32
    }

    /// `P impl I` / `P derives B` under `d`: known when P's argument and the
    /// bound are concrete. A conformance is decided by the same table the
    /// bounds are (conforms), a `derives` by the argument's bases.
    priv fn _constraint_vp(self,
                           c: unsafe *ConstraintExpr,
                           d: unsafe *Deduction) -> PartialPredValue {
        return self._constraint_vp_at(c, d, 0)
    }

    priv fn _constraint_vp_at(self,
                              c:     unsafe *ConstraintExpr,
                              d:     unsafe *Deduction,
                              depth: u32) -> PartialPredValue {
        var        out = PartialPredValue{}
        var unsafe *x  = self._constraint_arg(c, d)
        if c->rhs == &null {
            return out
        }

        if x == &null {
            out.known = self._open_bound_holds(c, d) || self._open_record_conforms(c, d, depth)
            out.v = 1
            return out
        }

        var unsafe *rhs = self._subst(c->rhs, d)
        if rhs == &null {
            return out
        }

        rhs = canon_unqual(rhs)
        if c->is_derives() {
            if !isa<RecordType>(rhs) {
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
        // tied is reported as the hidden member (report_hidden_tie).
        var unsafe *row = self.conforms(x, rhs)
        if row != &null && !row->ok && row->hidden != &null {
            return out
        }

        out.known = true
        out.v     = if (row != &null && row->ok) => (1) else => 0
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
    priv fn _open_record_conforms(self,
                                  c:     unsafe *ConstraintExpr,
                                  d:     unsafe *Deduction,
                                  depth: u32) -> bool {
        if depth > 8 || c->is_derives() {
            return false
        }

        var unsafe *id = dyn_cast<NamedIdentExpr>(self.tu.strip_parens(c->lhs))
        var unsafe *gp = if (id != &null) => (dyn_cast<Declarations::GenericParamDecl>(
                             id->resolved_decl,
                         ))
                         else => &null
        if gp == &null || gp->is_pack || gp->owner == &null {
            return false
        }

        var unsafe *b = d->lookup(gp->owner, gp->index)
        if b == &null {
            b = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        var unsafe *x   = if (b != &null) => (self._canon(b)) else => &null
        var unsafe *rhs = self._subst(c->rhs, d)
        if x == &null || rhs == &null {
            return false
        }

        x   = canon_unqual(x)
        rhs = canon_unqual(rhs)
        var unsafe *idecl = self._iface_decl(rhs)
        var unsafe *rd    = self.tu.record_decl(x)
        if !isa<RecordType>(x) || !x->is_dependent() || idecl == &null || rd == &null {
            return false
        }

        if decl_generic_params(unsafe (idecl as unsafe *Decl)).size() != 0 {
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
            var unsafe *ext = (*exts)[i]
            // An extension of one concrete instance (`extend Box<i32>`)
            // says nothing about `Box<E>`.
            if ext == &null
                || ext->target == &null
                || ext->target->canonical == &null
                || !ext->target->canonical->is_dependent()
                || !sub.extension_declares(ext, rhs) {
                continue
            }

            var ed = Deduction(self.sc, &null)
            if ed.unify(canon_unqual(ext->target->canonical), x, false) == ImplicitRank::None {
                continue
            }

            if self._clause_holds_at(
                decl_requires_clause(unsafe (ext as unsafe *Decl)),
                unsafe &ed,
                depth + 1,
            ) {
                return true
            }
        }

        return false
    }

    /// Every conjunct of `req` known true under `d`; no clause holds.
    priv fn _clause_holds_at(self, req: unsafe *Expr, d: unsafe *Deduction, depth: u32) -> bool {
        var cs = cxx::std::vector<unsafe *Expr>()
        conjuncts(req, unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var unsafe *e = self.tu.strip_parens(cs[i])
            var v = if (isa<ConstraintExpr>(e)) => (self._constraint_vp_at(
                        cast<ConstraintExpr>(e),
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
                             f:  unsafe *Declarations::FunctionDecl,
                             d:  unsafe *Deduction,
                             at: SourceRange) -> bool {
        return self._hidden_tie_in(self._clause_of(f), d, at, 0)
    }

    priv fn _hidden_tie_in(self,
                           e0:    unsafe *Expr,
                           d:     unsafe *Deduction,
                           at:    SourceRange,
                           depth: u32) -> bool {
        var unsafe *e = self.tu.strip_parens(e0)
        if e == &null || depth > 16 {
            return false
        }

        var unsafe *u = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            return self._hidden_tie_in(u->operand, d, at, depth + 1)
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            return self._hidden_tie_in(b->lhs, d, at, depth + 1)
                || self._hidden_tie_in(b->rhs, d, at, depth + 1)
        }

        var unsafe *ce = dyn_cast<ConstraintExpr>(e)
        if ce == &null || ce->is_derives() || ce->rhs == &null {
            return false
        }

        var unsafe *x = self._constraint_arg(ce, d)
        var unsafe *r = self._subst(ce->rhs, d)
        if x == &null || r == &null {
            return false
        }

        r = canon_unqual(r)
        if self._iface_decl(r) == &null {
            return false
        }

        var unsafe *row = self.conforms(x, r)
        if row == &null || row->ok || row->hidden == &null {
            return false
        }

        var unsafe *hr = row->hidden
        var unsafe *hf = dyn_cast<Declarations::FunctionDecl>(hr)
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
            var written = hr->visibility_range()
            if written.is_valid() {
                db.fix(written, "pub", f"make '{hn}' public")
            } else {
                db.insert(hr->range.start, "pub ", f"make '{hn}' public")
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
    priv fn _open_param(self,
                        c: unsafe *ConstraintExpr,
                        d: unsafe *Deduction) -> unsafe *GenericParamType {
        var unsafe *id = dyn_cast<NamedIdentExpr>(self.tu.strip_parens(c->lhs))
        if id == &null {
            return &null
        }

        var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        var unsafe *x = d->lookup(gp->owner, gp->index)
        if x == &null {
            x = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        if x == &null {
            return &null
        }

        var unsafe *cx = self._canon(x)
        if cx == &null {
            return &null
        }

        var unsafe *g = dyn_cast<GenericParamType>(canon_unqual(cx))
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
    priv fn _open_bound_holds(self, c: unsafe *ConstraintExpr, d: unsafe *Deduction) -> bool {
        var unsafe *g = self._open_param(c, d)
        if g == &null {
            return false
        }

        var unsafe *rhs = self._subst(c->rhs, d)
        if rhs == &null {
            return false
        }

        rhs = canon_unqual(rhs)
        var it = self.sc->bounds.find(g->owner as usize as u64)
        if it == self.sc->bounds.end() {
            it = self.sc->bounds.find(
                NameLookup::representative(g->owner) as usize as u64,
            )
        }

        if it == self.sc->bounds.end() {
            return self._clause_grants(g, c, rhs)
        }

        var *_set = &it->second
        var list = if (c->is_derives()) => (&_set->derives_constraints)
                   else => &_set->impl_constraints
        for var i: usize = 0; i < list->size(); ++i {
            var unsafe *b = (*list)[i]
            var unsafe *id = if (b != &null) => (dyn_cast<NamedIdentExpr>(
                                 self.tu.strip_parens(b->lhs),
                             ))
                             else => &null
            if id == &null || b->rhs == &null || b->rhs->canonical == &null {
                continue
            }

            var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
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

            var unsafe *have = canon_unqual(b->rhs->canonical)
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
    priv fn _iface_grants(self, have: unsafe *Type, rhs: unsafe *Type) -> bool {
        if have == rhs {
            return true
        }

        var unsafe *want = self._iface_decl(rhs)
        return want != &null
            && want->generic_params.size() == 0
            && self._iface_decl_derives(self._iface_decl(have), want, 0)
    }

    /// _open_bound_holds through the clauses in force for the body being
    /// checked (TypeUtil::body_clauses): a member's `requires T impl I`
    /// lets it call what needs `T impl I`.
    priv fn _clause_grants(self,
                           g:   unsafe *GenericParamType,
                           c:   unsafe *ConstraintExpr,
                           rhs: unsafe *Type) -> bool {
        if c->is_derives() {
            return false
        }

        var cis = cxx::std::vector<unsafe *Type>()
        self.tu.append_clause_ifaces(unsafe (g as unsafe *Type), &cis)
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
    pub fn open_conjuncts(self,
                          f:   unsafe *Declarations::FunctionDecl,
                          d:   unsafe *Deduction,
                          out: unsafe *cxx::std::vector<unsafe *Expr>) {
        var cs = cxx::std::vector<unsafe *Expr>()
        conjuncts(self._clause_of(f), unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var v = self._conjunct_vp(cs[i], d)
            if !v.known && self._tests_open(f, cs[i], d, 0) {
                out->push_back(cs[i])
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
                              req:  unsafe *Expr,
                              d:    unsafe *Deduction,
                              open: unsafe *(unsafe *GenericParamType)) -> unsafe *Expr {
        var cs = cxx::std::vector<unsafe *Expr>()
        conjuncts(req, unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if cs[i] == &null || isa<ConstraintExpr>(cs[i]) {
                continue
            }

            var g: unsafe *GenericParamType = &null
            if self._ungranted(cs[i], d, unsafe &g, 0) && g != &null {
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
                       e0:    unsafe *Expr,
                       d:     unsafe *Deduction,
                       open:  unsafe *(unsafe *GenericParamType),
                       depth: u32) -> bool {
        var unsafe *e = self.tu.strip_parens(e0)
        if e == &null || depth > 16 {
            return false
        }

        var unsafe *c = dyn_cast<ConstraintExpr>(e)
        if c != &null {
            if c->is_derives() {
                return false
            }

            var unsafe *g = self._open_param(c, d)
            if g == &null {
                var v = self._constraint_vp(c, d)
                return v.known && v.v == 0
            }

            // A `derives`-bounded parameter is taken on trust, as
            // CallTyping::_param_meets takes it for a single bound.
            var unsafe *gt = unsafe (g as unsafe *Type)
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

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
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
    pub fn clause_decided_true(self,
                               f: unsafe *Declarations::FunctionDecl,
                               d: unsafe *Deduction) -> bool {
        var cs = cxx::std::vector<unsafe *Expr>()
        conjuncts(self._clause_of(f), unsafe &cs)
        conjuncts(self._ext_clause_of(f), unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var v = self._conjunct_vp(cs[i], d)
            if !v.known || v.v == 0 {
                return false
            }
        }

        return true
    }

    /// `d` binds one of `f`'s generic parameters to a dependent type: the
    /// call is in a generic body and an argument's type is open there.
    priv fn _binds_open(self, f: unsafe *Declarations::FunctionDecl, d: unsafe *Deduction) -> bool {
        var unsafe *fd = unsafe (f as unsafe *Decl)
        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var unsafe *x = d->lookup(fd, i as u32)
            if x == &null {
                x = d->lookup(NameLookup::representative(fd), i as u32)
            }

            var unsafe *cx = if (x != &null) => (self._canon(x)) else => &null
            if cx != &null && (cx->is_dependent() || cx->is_instantiation_dependent()) {
                return true
            }
        }

        return false
    }

    /// Conjunct `c` under `d`.
    priv fn _conjunct_vp(self, c: unsafe *Expr, d: unsafe *Deduction) -> PartialPredValue {
        var unsafe *e = self.tu.strip_parens(c)
        if isa<ConstraintExpr>(e) {
            return self._constraint_vp(cast<ConstraintExpr>(e), d)
        }

        return self._vp(e, d, 0)
    }

    /// `e` tests an open parameter: a conformance or `derives` of one,
    /// under any connective, or any other predicate of a candidate `f`
    /// whose arguments include one (_binds_open).
    priv fn _tests_open(self,
                        f:     unsafe *Declarations::FunctionDecl,
                        e0:    unsafe *Expr,
                        d:     unsafe *Deduction,
                        depth: u32) -> bool {
        var unsafe *e = self.tu.strip_parens(e0)
        if e == &null || depth > 16 {
            return false
        }

        if isa<ConstraintExpr>(e) {
            return self._open_param(cast<ConstraintExpr>(e), d) != &null
        }

        var unsafe *u = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            return self._tests_open(f, u->operand, d, depth + 1)
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            return self._tests_open(f, b->lhs, d, depth + 1)
                || self._tests_open(f, b->rhs, d, depth + 1)
        }

        return self._binds_open(f, d)
    }

    /// How open conjunct `c` reads in a note, and whether a bound on the
    /// open parameter can establish it: `'T' implements 'I'` can (the bound
    /// `T impl I`, in `bound` when `I` is nameable from this file, with
    /// `hidden` set when it is not), `'T' does not implement 'I'` and any
    /// other predicate cannot.
    pub fn open_conjunct_text(self,
                              c:      unsafe *Expr,
                              d:      unsafe *Deduction,
                              bound:  unsafe *string,
                              hidden: unsafe *bool) -> string {
        var unsafe *e  = self.tu.strip_parens(c)
        var        neg = false
        var unsafe *u  = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null
            && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot) {
            neg = true
            e   = self.tu.strip_parens(u->operand)
        }

        var unsafe *ce = dyn_cast<ConstraintExpr>(e)
        if ce == &null || ce->rhs == &null {
            return ""
        }

        var unsafe *g = self._open_param(ce, d)
        var unsafe *r = self._subst(ce->rhs, d)
        if g == &null || r == &null {
            return ""
        }

        var ps  = self.tu.str(unsafe (g as unsafe *Type))
        var rs  = self.tu.str(canon_unqual(r))
        var how = if (ce->is_derives()) => ("derive") else => "implement"
        if neg {
            return f"'{ps}' does not {how} '{rs}'"
        }

        var kw = if (ce->is_derives()) => ("derives") else => "impl"
        *bound = f"{ps} {kw} {rs}"
        var unsafe *rd = self._record_of_bound(canon_unqual(r))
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
    priv fn _record_of_bound(self, t: unsafe *Type) -> unsafe *Decl {
        if t == &null || !isa<RecordType>(t) {
            return &null
        }

        return NameLookup::representative(cast<RecordType>(t)->decl)
    }

    /// `T = i32, U = *A`: `owner`'s parameters as `d` binds them, those
    /// it binds.
    priv fn _bindings_text(self, owner: unsafe *Decl, d: unsafe *Deduction) -> string {
        var s   = ""
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var unsafe *gp = gps[i]
            if gp == &null || gp->is_pack {
                continue
            }

            var unsafe *x = d->lookup(owner, gp->index)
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
    priv fn _constraint_arg(self, c: unsafe *ConstraintExpr, d: unsafe *Deduction) -> unsafe *Type {
        var unsafe *id = dyn_cast<NamedIdentExpr>(self.tu.strip_parens(c->lhs))
        if id == &null {
            return &null
        }

        var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if gp == &null || gp->is_pack || gp->owner == &null {
            return &null
        }

        var unsafe *x = d->lookup(gp->owner, gp->index)
        if x == &null {
            x = d->lookup(NameLookup::representative(gp->owner), gp->index)
        }

        if x == &null {
            return &null
        }

        var unsafe *cx = self._canon(x)
        if cx == &null || cx->is_dependent() || cx->is_instantiation_dependent() {
            return &null
        }

        return canon_unqual(cx)
    }

    /// `: it has no 'copy'`, naming the first requirement of `iface` that
    /// `x` does not meet (a transfer requirement by its category), or "".
    priv fn _missing_text(self, x: unsafe *Type, iface: unsafe *Type) -> string {
        var unsafe *row = self.conforms(x, iface)
        if row == &null || row->ok {
            return ""
        }

        for var i: usize = 0; i < row->witnesses.size() && i < row->reqs.size(); ++i {
            if row->witnesses[i] != &null {
                continue
            }

            var unsafe *m = dyn_cast<Declarations::FunctionDecl>(row->reqs[i])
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
    priv fn _why_true(self, e0: unsafe *Expr, d: unsafe *Deduction, depth: u32) -> string {
        var unsafe *e = self.tu.strip_parens(e0)
        if e == &null || depth >= 16 {
            return ""
        }

        var unsafe *ce = dyn_cast<ConstraintExpr>(e)
        if ce != &null {
            var unsafe *x = self._constraint_arg(ce, d)
            var unsafe *r = self._subst(ce->rhs, d)
            if x == &null && r != &null && self._open_bound_holds(ce, d) {
                var how = if (ce->is_derives()) => ("derives") else => "implements"
                var og = self._open_param(ce, d)
                return f"'{self.tu.str(og)}' is bounded so that it {how} '{self.tu.str(canon_unqual(r))}'"
            }

            if x == &null || r == &null {
                return ""
            }

            var how = if (ce->is_derives()) => ("derives") else => "implements"
            return f"'{self.tu.str(x)}' {how} '{self.tu.str(canon_unqual(r))}'"
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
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
    priv fn _why_false(self,
                       e0:         unsafe *Expr,
                       d:          unsafe *Deduction,
                       depth:      u32,
                       const args: string) -> string {
        var unsafe *e = self.tu.strip_parens(e0)
        if e != &null && depth < 16 && isa<ConstraintExpr>(e) {
            var unsafe *c = cast<ConstraintExpr>(e)
            var unsafe *x = self._constraint_arg(c, d)
            var unsafe *r = self._subst(c->rhs, d)
            if x != &null && r != &null {
                var how = if (c->is_derives()) => ("derive") else => "implement"
                var why = f"'{self.tu.str(x)}' does not {how} '{self.tu.str(canon_unqual(r))}'"
                if !c->is_derives() {
                    why += self._missing_text(x, canon_unqual(r))
                }

                return why
            }
        }

        var unsafe *u = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null
            && depth < 16
            && (u->op_token.kind == TokenKind::OpExclaim || u->op_token.kind == TokenKind::KwNot) {
            var t = self._why_true(u->operand, d, depth + 1)
            if t.size() > 0 {
                return t
            }
        }

        var unsafe *b = dyn_cast<BinaryOperatorExpr>(e)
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
                            e:     unsafe *InstanceEntry,
                            prim:  unsafe *Decl,
                            at:    SourceRange,
                            chain: unsafe *InstanceEntry) -> bool {
        var ok  = true
        var gps = decl_generic_params(prim)
        for var i: usize = 0; i < gps.size(); ++i {
            var unsafe *gp = gps[i]
            if gp == &null || gp->is_pack {
                continue
            }

            var kw = Self::_kind_keyword(gp->kind_bound)
            if kw.size() == 0 {
                continue
            }

            var unsafe *x = self._arg_of(e, prim, gp)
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
                self.chain_notes(unsafe &bd, chain)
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
    priv static fn _kind_of_type(t: unsafe *Type) -> Declarations::GenericParamKindBound {
        var unsafe *c = canon_unqual(t)
        if c == &null || !isa<RecordType>(c) {
            return Declarations::GenericParamKindBound::Any
        }

        var unsafe *d = cast<RecordType>(c)->decl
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
    priv fn _derives_bounds(self, e: unsafe *Expr, out: unsafe *[unsafe *ConstraintExpr]) {
        var cs = cxx::std::vector<unsafe *ConstraintExpr>()
        constraint_conjuncts(e, unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if cs[i]->is_derives() {
                out->push(cs[i])
            }
        }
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
    priv fn _check_selection(self, e: unsafe *InstanceEntry) {
        if e == &null || !e->use_at.start.is_valid() {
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
                e->ambiguous_a->range.start,
                "matches this partial specialization",
            )

            b.note(
                DiagCode(DiagID::SC157N),
                e->ambiguous_b->range.start,
                "and this one, and neither is more specialized than the other",
            )

            self.chain_notes(unsafe &b, e)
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
                e->undecided->range.start,
                "its 'requires' clause is decided at compile time only from literals and the 'sizeof' / 'alignof' of builtins, pointers and arrays of them",
            )

            self.chain_notes(unsafe &b, e)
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
    priv fn _check_dynamic_layout(self, e: unsafe *InstanceEntry) {
        if e == &null || e->primary == &null || !isa<Declarations::FunctionDecl>(e->primary) {
            return
        }

        if !self._is_lang(e->primary, WellKnownType::DynamicSize)
            && !self._is_lang(e->primary, WellKnownType::DynamicAlign) {
            return
        }

        if !e->use_at.start.is_valid() || e->args.size() != 1 {
            return
        }

        var unsafe *t = self._canon(e->args[0])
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
            f"'{self._inst_name(e)}' needs the layout of what a '*{ts}' points at, but '{ts}' is polymorphic and has no virtual destructor",
        )

        b.first(e->use_at)
        var unsafe *rd = cast<RecordType>(t)->decl
        if rd != &null {
            b.note(
                DiagCode(DiagID::SC159N),
                rd->range.start,
                f"declare 'virtual fn op finally(self)' in '{ts}'",
            )->child_first(rd->range)
        }

        self.chain_notes(unsafe &b, e)
        b.emit()
    }

    priv fn _check_facts(self, e: unsafe *InstanceEntry) {
        if e == &null || e->primary == &null || isa<Declarations::FunctionDecl>(e->primary) {
            return
        }

        if !e->use_at.start.is_valid() {
            return
        }

        var fails: [LifecycleFailure]
        lifecycle_of(self.sc)->instance_failures(e, unsafe &fails)
        for var i: usize = 0; i < fails.size(); ++i {
            var *x = &fails[i]
            var b = self.sc->diag->report(x->id, e->use_at.start, x->msg.copy())
            b.first(e->use_at, f"'{self._inst_name(e)}' is instantiated here")
            for var k: usize = 0; k < x->note_ids.size(); ++k {
                b.note(
                    DiagCode(x->note_ids[k]),
                    x->note_at[k].start,
                    x->note_msg[k],
                )->child_first(x->note_at[k])
            }

            self.chain_notes(unsafe &b, e)
            b.emit()
        }
    }

    /// THE discovery fixpoint (Compiler/Spec/Generics.md#m1-enumeration): walk every live instance's reach,
    /// a batch at a time in worklist (mint) order, until a walk makes nothing
    /// new live. Run at the end of each TU's checks, and again by M1, where
    /// it finds the worklist empty unless something after the checks made an
    /// instance live. A chain longer than --cmax-generic-depth is an error
    /// (_too_deep), never a silent stop.
    fn discover(self) {
        var unsafe *reg = self.sc->instances
        if reg == &null {
            return
        }

        var batch = cxx::std::vector<unsafe *InstanceEntry>()
        reg->drain(unsafe &batch)
        // M1's pass is a fresh one: a row's member lookup needs the
        // extension index run() builds.
        if batch.size() > 0 && !self._indexed {
            self.ml.index_extensions()
            self._indexed = true
        }

        while batch.size() > 0 {
            for var i: usize = 0; i < batch.size(); ++i {
                reg->set_checked(batch[i])
                self._walk(batch[i])
            }

            batch.clear()
            reg->drain(unsafe &batch)
        }
    }

    /// Instance `e`'s argument for `gp`, a parameter of `prim` or of its
    /// extension: instance arguments run in Speller::template_params order,
    /// an extension's first.
    priv fn _arg_of(self,
                    e:    unsafe *InstanceEntry,
                    prim: unsafe *Decl,
                    gp:   unsafe *Declarations::GenericParamDecl) -> unsafe *Type {
        var        off: usize = 0
        var unsafe *x         = decl_extension_of(prim)
        if x != &null {
            var eps = decl_generic_params(unsafe (x as unsafe *Decl))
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

    /// Walk live `e`'s primary's body (a record's: its methods, and its
    /// fields' types) for the dependent uses that become instances
    /// under `e`'s arguments. Each is minted, linked (InstanceEntry::reached:
    /// every plan holding `e` homes or `extern`s it, and admits its rows,
    /// Compiler/Spec/Witnesses.md#emission) and made live one hop below `e`, which checks its
    /// bounds; its own reach is the worklist's next batch. The cycle state
    /// is the entry's (`checked`), never the decl's: every function instance
    /// shares its primary's decl.
    priv fn _walk(self, e: unsafe *InstanceEntry) {
        var unsafe *prim = e->primary
        if prim == &null {
            return
        }

        // A record instance laid out by a partial specialization has that
        // partial's members and no others: the primary's are never
        // instantiated for it, and what they name at these arguments
        // (`[T]` of the primary at `T = const X`) is no instance of the
        // program.
        var unsafe *body = prim
        if !isa<Declarations::FunctionDecl>(prim) && e->pattern != &null {
            body = e->pattern
        }

        var uses = _NestedUses()
        if isa<Declarations::FunctionDecl>(prim) {
            uses.dispatch_decl(prim)
        } else {
            var ms               = self._methods_of(body)
            var rt: unsafe *Type = &null
            if e->decl != &null {
                rt = self.sc->types->record(e->decl, unsafe &e->args)
            }

            for var i: usize = 0; i < ms.size(); ++i {
                if ms[i] != &null && !self._dropped_at(ms[i], rt) {
                    uses.dispatch_decl(unsafe (ms[i] as unsafe *Decl))
                }
            }

            // The fields' types are instantiated with the record (C++ checks a
            // constrained template's bounds even where it is only named, as
            // behind a pointer), and a field is no method's use.
            var fs = self._fields_of(body)
            for var i: usize = 0; i < fs.size(); ++i {
                var unsafe *f = fs[i]
                if f == &null || f->type_ == &null {
                    continue
                }

                var unsafe *ft = self._canon(f->type_)
                if ft == &null || !ft->is_dependent() {
                    continue
                }

                uses.types.push(f->type_)
                uses.type_at.push(f->range)
            }
        }

        if uses.calls.size() == 0 && uses.types.size() == 0 {
            return
        }

        var d = Deduction(self.sc, &null)
        if body == prim {
            self._bind_instance(&d, e, prim)
        } else {
            // The partial's own parameters, at what its pattern bound them
            // to: `T` of `Slice<const T>` is `X` for `Slice<const X>`.
            var        gps = decl_generic_params(body)
            var unsafe *br = NameLookup::representative(body)
            for var i: usize = 0; i < gps.size() && i < e->pattern_args.size(); ++i {
                if gps[i] != &null {
                    d.bind(br, gps[i]->index, e->pattern_args[i])
                }
            }
        }

        for var i: usize = 0; i < uses.calls.size(); ++i {
            var unsafe *c      = uses.calls[i]
            var unsafe *callee = callee_decl(c)
            if callee == &null || self._owned_by_interface(callee) {
                continue
            }

            var args  = cxx::std::vector<unsafe *Type>()
            var whole = true
            for var k: usize = 0; k < c->dep_args.size(); ++k {
                var unsafe *s = d.substitute(c->dep_args[k])
                if s == &null || s->is_dependent() || s->is_instantiation_dependent() {
                    whole = false
                    break
                }

                args.push_back(canon_unqual(s))
            }

            if !whole { // a parameter of an inner generic: that one's instances reach it.
                continue
            }

            var unsafe *rep = NameLookup::representative(callee)
            if e->depth >= self._depth_limit() {
                var unsafe *have = self.sc->instances->find(rep, unsafe &args)
                if have == &null || have->depth == 0 {
                    self._too_deep_at(
                        e,
                        self._spell(rep, unsafe &args),
                        c->range,
                    )

                    return
                }
            }

            var unsafe *ne = GenericArgs::instance(self.sc, rep, unsafe &args)

            if ne == &null {
                continue
            }

            self.sc->instances->add_reach(e, ne)
            // Its failure is reported at the root use, the hop notes saying
            // which body asked for it (chain_notes).
            if self.sc->instances->mark_live(
                ne,
                SourceRange::invalid(),
                e,
                c->range,
            ) {
                self._check_bounds(ne)
            }
        }

        for var i: usize = 0; i < uses.types.size(); ++i {
            var unsafe *s = d.substitute(self._canon(uses.types[i]))
            if s == &null || s->is_dependent() {
                continue
            }

            var at = uses.type_at[i]
            if !at.start.is_valid() {
                at = e->use_at
            }

            if !self._take_type(e, s, at, 0) {
                return
            }
        }
    }

    /// Every record instance in substituted type `t`, as _check_type finds
    /// them, each linked as reached by `outer` and made live below it at
    /// `at`. False when the chain ran past the depth limit (reported).
    priv fn _take_type(self,
                       outer: unsafe *InstanceEntry,
                       t:     unsafe *Type,
                       at:    SourceRange,
                       depth: u32) -> bool {
        var unsafe *c = self._canon(t)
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
                var unsafe *r = cast<RecordType>(c)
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

                var unsafe *ne = self.sc->instances->entry_of(r->decl)
                if ne == &null {
                    return true
                }

                self.sc->instances->add_reach(outer, ne)
                if ne->depth > 0 {
                    return true
                }

                if outer->depth >= self._depth_limit() {
                    self._too_deep_at(outer, self.tu.str(c), at)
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
    /// the chain's first three and last three instances.
    priv fn _too_deep_at(self, e: unsafe *InstanceEntry, const next: string, at: SourceRange) {
        var        chain: [unsafe *InstanceEntry]
        var unsafe *r                             = e
        while r != &null {
            chain.push(r)
            r = r->via
        }

        var unsafe *root = chain[chain.size() - 1]
        for var i: usize = 0; i < self._too_deep.size(); ++i {
            if self._too_deep[i] == root {
                return
            }
        }

        self._too_deep.push(root)
        var names: [string]
        for var i: usize = chain.size(); i > 0; --i {
            names.push(self._inst_name(chain[i - 1]))
        }

        names.push(next.copy())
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
            f"instantiation depth exceeds {lim}: {shown}",
        )

        b.first(e->use_at, "the chain starts here")
        if at.start.is_valid() {
            b.note(
                at.start,
                f"'{next}' is required here, instantiation {lim + 1} of the chain",
            )->child_first(at)
        }

        b.note("the limit is set by --cmax-generic-depth")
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
    fn chain_notes(self, b: unsafe *DiagBuilder, e: unsafe *InstanceEntry) {
        var        hops: [unsafe *InstanceEntry]
        var unsafe *h                            = e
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

            var unsafe *hp = hops[i]
            if !hp->via_at.start.is_valid() {
                continue
            }

            b->note(
                hp->via_at.start,
                f"in instantiation of '{self._inst_name(hp)}' required here",
            )->child_first(hp->via_at)
        }
    }

    /// `e` as the user reads it: `Wrap<Metric>`, `inner<Wrap<Metric>>`.
    priv fn _inst_name(self, e: unsafe *InstanceEntry) -> string {
        if e->decl != &null && !isa<Declarations::FunctionDecl>(e->primary) {
            var unsafe *t = self.sc->types->record(e->decl, unsafe &e->args)
            if t != &null {
                return self.tu.str(t)
            }
        }

        return self._spell(e->primary, unsafe &e->args)
    }

    priv fn _spell(self,
                   prim: unsafe *Decl,
                   args: unsafe *cxx::std::vector<unsafe *Type>) -> string {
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

    /// `e`'s arguments bound to `prim`'s parameters (an extension
    /// member's extension's first; a record method's body sees its record's).
    priv fn _bind_instance(self, d: *Deduction, e: unsafe *InstanceEntry, prim: unsafe *Decl) {
        var        k: usize = 0
        var unsafe *x       = decl_extension_of(prim)
        if x != &null {
            var        eps = decl_generic_params(x)
            var unsafe *xr = NameLookup::representative(x)
            for var i: usize = 0; i < eps.size() && k < e->args.size(); ++i {
                if eps[i] != &null {
                    d->bind(xr, eps[i]->index, e->args[k])
                }

                k += 1
            }
        }

        var        gps = decl_generic_params(prim)
        var unsafe *pr = NameLookup::representative(prim)
        for var i: usize = 0; i < gps.size() && k < e->args.size(); ++i {
            if gps[i] != &null {
                d->bind(pr, gps[i]->index, e->args[k])
            }

            k += 1
        }
    }

    priv fn _fields_of(self, d: unsafe *Decl) -> FrozenList<unsafe *Declarations::FieldDecl> {
        if isa<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(d)->fields
        }

        if isa<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(d)->fields
        }

        if isa<Declarations::UnionDecl>(d) {
            return cast<Declarations::UnionDecl>(d)->fields
        }

        return create_empty_frozen_list<unsafe *Declarations::FieldDecl>()
    }

    priv fn _methods_of(self, d: unsafe *Decl) -> FrozenList<unsafe *Declarations::FunctionDecl> {
        if isa<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(d)->methods
        }

        if isa<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(d)->methods
        }

        if isa<Declarations::UnionDecl>(d) {
            return cast<Declarations::UnionDecl>(d)->methods
        }

        return create_empty_frozen_list<unsafe *Declarations::FunctionDecl>()
    }

    /// `row` and the rows of its interface's `derives` closure, each once:
    /// a call bound to a base's requirement goes through the BASE's witness
    /// (Compiler/Spec/Witnesses.md#interfaces-case-by-case), so the instance needs that row too, and a base
    /// requirement `x` does not meet is the bound's failure, reported at
    /// `at` like the bound's own. False when one was reported.
    priv fn _push_closure(self,
                          row:        unsafe *ConformanceRow,
                          x:          unsafe *Type,
                          @inout out: cxx::std::vector<unsafe *ConformanceRow>,
                          at:         SourceRange,
                          b:          unsafe *ConstraintExpr) -> bool {
        for var i: usize = 0; i < out.size(); ++i {
            if (out)[i] == row {
                return true
            }
        }

        // One row covers the interface's whole composed requirement list,
        // inherited requirements included (InterfaceComposition): a call
        // through the bound goes through the bound's witness, so there are no
        // base rows to add.
        out.push_back(row)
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
    fn conforms(self,
                x:        unsafe *Type,
                iface:    unsafe *Type,
                declared: unsafe *Decl = &null) -> unsafe *ConformanceRow {
        var unsafe *hit = self.sc->instances->row_find(x, iface)
        if hit != &null && self._usable(hit) {
            return hit
        }

        var unsafe *idecl = self._iface_decl(iface)
        if idecl == &null {
            return &null
        }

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
        var decls: [unsafe *Decl]
        var srcs:  [unsafe *Type]
        self._reqs(idecl, iface, &decls, &srcs)
        for var i: usize = 0; i < decls.size(); ++i {
            var unsafe *m = dyn_cast<Declarations::FunctionDecl>(decls[i])
            var w:  unsafe *Decl   = &null
            var ea: [unsafe *Type]
            var at: unsafe *Type   = &null
            var unsafe *ta = dyn_cast<Declarations::TypeAliasDecl>(decls[i])
            if ta != &null {
                w = self._assoc_implementation(x, iface, ta, unsafe &at)
                // The supplied type must meet the associated type's own
                // bounds (`type Item impl Display`).
                if w != &null
                    && at != &null
                    && !self._assoc_bounds_met(
                        at,
                        ta,
                        x,
                        if (srcs[i] != &null) => (srcs[i]) else => iface,
                        &row.assoc_rows,
                    ) {
                    w = &null
                }

                if w == &null {
                    row.ok = false
                }
            }

            if m != &null {
                var unsafe *k = self._iface_decl(srcs[i])
                w = self._implementation(x, srcs[i], k, m)
                // A `priv` / `prot` member meets a requirement only for an
                // `impl` declared in its own file (_witness_access_ok).
                if w != &null && !self._witness_access_ok(w, x, idecl) {
                    if self._hidden == &null {
                        self._hidden = w
                    }

                    w = &null
                }

                // A member whose `requires` clause is false for this
                // instance is dropped from it by C++ (Speller::member_requires):
                // `copy` on `[Mv]` meets no `Copyable`.
                var unsafe *mf = dyn_cast<Declarations::FunctionDecl>(w)
                if mf != &null && self._dropped_from(mf, x) {
                    w = &null
                }

                // A constructor slot's witness may be the record itself (its
                // implicit default constructor), which has no extension.
                var unsafe *wf = dyn_cast<Declarations::FunctionDecl>(w)
                if w == &null || wf != &null && !self._ext_args(wf, x, &ea) {
                    row.ok = false
                }
            }

            row.witnesses.push_back(w)
            row.reqs.push_back(decls[i])
            row.sources.push_back(srcs[i])
            row.assoc_types.push_back(at)
            row.ext_arg_count.push_back(ea.size())
            for var k2: usize = 0; k2 < ea.size(); ++k2 {
                row.ext_args.push_back(ea[k2])
            }
        }

        row.hidden = self._hidden
        if hit != &null {
            if row.ok {
                row.ok    = false
                row.clash = hit
            }

            return self.sc->instances->row_detached(unsafe &row)
        }

        if !row.ok {
            return self.sc->instances->row_detached(unsafe &row)
        }

        row.covered_by = self._covering(x, iface, unsafe &row)
        if !x->is_dependent() {
            for var i: usize = 0; i < row.witnesses.size(); ++i {
                var unsafe *wf = dyn_cast<Declarations::FunctionDecl>(
                    row.witnesses[i],
                )

                if wf != &null {
                    self._extension_bound_rows(
                        wf,
                        x,
                        unsafe &row.bound_rows,
                        &null,
                    )
                }
            }
        }

        row.seen_by.push_back(self.sc->ctx->fid)
        return self.sc->instances->row_add(unsafe &row)
    }

    /// ## visibility (the extension-visibility rule, per TU)

    /// The member _implementation skipped last because this TU cannot see
    /// it, though it matched: why a detached row is not ok.
    priv var _hidden: unsafe *Decl = &null
    // The extension-visible set (imports, and what they re-export) lives on
    // SemaContext (sees_extension_file): member and operator lookup filter
    // by the same set.

    /// Table row `row` is usable in this TU: each implementing decl that is
    /// an extension member is in this TU's extension-visible set (an own
    /// member is visible wherever its type is). Remembered on the row
    /// (seen_by), so a second ask is one lookup.
    priv fn _usable(self, row: unsafe *ConformanceRow) -> bool {
        var fid = self.sc->ctx->fid
        if self.sc->instances->row_visible_in(row, fid) {
            return true
        }

        for var i: usize = 0; i < row->witnesses.size(); ++i {
            var unsafe *w = row->witnesses[i]
            if w != &null && !self._sees(w) {
                return false
            }
        }

        self.sc->instances->row_mark_visible(row, fid)
        return true
    }

    /// `d` may implement a requirement here: not an extension member, or
    /// one in a file this TU imports or gets re-exported (sees_extension_file).
    priv fn _sees(self, d: unsafe *Decl) -> bool {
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
                               w:     unsafe *Decl,
                               x:     unsafe *Type,
                               idecl: unsafe *Declarations::InterfaceDecl) -> bool {
        var unsafe *f = dyn_cast<Declarations::FunctionDecl>(w)
        if f == &null || f->is_implicit || idecl == &null {
            return true
        }

        var unsafe *vd = visibility_decl(w)
        var        v   = vd->visibility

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

        var unsafe *rd = self.tu.record_decl(canon_unqual(x))
        if rd == &null {
            return true
        }

        var unsafe *rec = NameLookup::representative(
            decl_pattern(NameLookup::representative(rd)),
        )

        var home = self.tu.fid_of(w)
        if self.tu.fid_of(rec) == home {
            var edges = decl_implements(rec)
            if self._impl_edges_name(&edges, idecl) {
                return true
            }
        }

        var unsafe *htu = NameLookup::tu_of(w->semantic_dc)
        if htu == &null || htu->program == &null {
            return false
        }

        var *items = &htu->program->items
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
                          d:     unsafe *Decl,
                          rec:   unsafe *Decl,
                          idecl: unsafe *Declarations::InterfaceDecl,
                          depth: u32) -> bool {
        if d == &null || depth > 32 {
            return false
        }

        if isa<Declarations::VisibilityGroupDecl>(d) {
            var unsafe *g = cast<Declarations::VisibilityGroupDecl>(d)
            for var i: usize = 0; i < g->members.size(); ++i {
                if self._ext_declares(g->members[i], rec, idecl, depth + 1) {
                    return true
                }
            }

            return false
        }

        if isa<Declarations::ModuleDecl>(d) {
            var unsafe *dc = unsafe (cast<Declarations::ModuleDecl>(d) as unsafe *DeclContext)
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

        var unsafe *x = dyn_cast<Declarations::ExtensionDecl>(d)
        if x == &null || x->target == &null || x->target->canonical == &null {
            return false
        }

        var unsafe *td = self.tu.record_decl(canon_unqual(x->target->canonical))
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
                             idecl: unsafe *Declarations::InterfaceDecl) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            var unsafe *e = list->get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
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
                                have:  unsafe *Declarations::InterfaceDecl,
                                want:  unsafe *Declarations::InterfaceDecl,
                                depth: u32) -> bool {
        if have == &null || want == &null || depth > 32 {
            return false
        }

        if (have) == want {
            return true
        }

        for var i: usize = 0; i < have->derives_list.size(); ++i {
            var unsafe *e = have->derives_list.get(i)
            if e == &null || e->base == &null || e->base->canonical == &null {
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
    priv fn _covering(self,
                      x:     unsafe *Type,
                      iface: unsafe *Type,
                      row:   unsafe *ConformanceRow) -> unsafe *ConformanceRow {
        if !isa<RecordType>(x) || x->is_dependent() {
            return &null
        }

        var unsafe *xd = cast<RecordType>(x)->decl
        if xd == &null || !decl_is_instance(xd) {
            return &null
        }

        var unsafe *pat = NameLookup::representative(self.sc->body_of(xd)) // a selected partial's `impl` list.
        if pat == &null {
            return &null
        }

        var edges = decl_implements(pat)
        for var i: usize = 0; i < edges.size(); ++i {
            var unsafe *g = self._covers(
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
            var unsafe *e = (*exts)[i]
            if e == &null || e->is_poisoned() || e->target == &null {
                continue
            }

            if decl_generic_params(unsafe (e as unsafe *Decl)).size() == 0 {
                continue
            }

            for var k: usize = 0; k < e->implements.size(); ++k {
                var unsafe *g = self._covers(
                    unsafe (e as unsafe *Decl),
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

    /// _covering for one `impl` edge `base` of `by`, whose conformer is
    /// `gx`: its generic row when that covers `row`, else null.
    priv fn _covers(self,
                    by:    unsafe *Decl,
                    gx:    unsafe *Type,
                    base:  unsafe *Type,
                    x:     unsafe *Type,
                    iface: unsafe *Type,
                    row:   unsafe *ConformanceRow) -> unsafe *ConformanceRow {
        if gx == &null || base == &null || !gx->is_dependent() {
            return &null
        }

        var unsafe *bi = self._canon(base)
        if bi == &null || (unsafe (self._iface_decl(bi) as unsafe *Decl)) != row->iface_decl {
            return &null
        }

        var d = Deduction(self.sc, &null)
        if d.unify(gx, x, false) == ImplicitRank::None {
            return &null
        }

        var unsafe *at = d.substitute(bi)
        if at == &null || canon_unqual(at) != iface {
            return &null
        }

        // The table's generic row whoever can see it: coverage decides which
        // C++ specialization is THE witness, a program-wide fact (D7), not a
        // per-TU one.
        var unsafe *g = self.sc->instances->row_find(gx, bi)
        if g == &null {
            g = self.conforms(gx, bi, by)
        }

        if g == &null || !g->ok || g->witnesses.size() != row->witnesses.size() {
            return &null
        }

        for var i: usize = 0; i < g->witnesses.size(); ++i {
            if self._entity(g->witnesses[i]) != self._entity(row->witnesses[i]) {
                return &null
            }
        }

        return g
    }

    /// `d` as one entity across a pattern and its instances: a constructor
    /// slot's witness is the record, `Wrap` in a generic row and `Wrap<i32>`
    /// in a concrete one.
    priv fn _entity(self, d: unsafe *Decl) -> unsafe *Decl {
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
                  idecl:        unsafe *Declarations::InterfaceDecl,
                  iface:        unsafe *Type,
                  @inout decls: [unsafe *Decl],
                  @inout srcs:  [unsafe *Type]) {
        if idecl->compose_state != 2 {
            for var i: usize = 0; i < idecl->methods.size(); ++i {
                decls.push(idecl->methods[i])
                srcs.push(iface)
            }

            return
        }

        for var i: usize = 0; i < idecl->requirements.size(); ++i {
            var unsafe *r = idecl->requirements.get(i)
            decls.push(r->decl)
            srcs.push(self._through_iface(self._canon(r->source), iface))
        }
    }

    /// The arguments `x` binds a GENERIC extension's parameters to, when
    /// `f` is its member (`extend <E> Wrap<E>` reached through `Wrap<i32>`:
    /// [i32]), appended to `out`; nothing for any other `f`. False when
    /// the target does not match `x` or leaves a parameter unbound.
    priv fn _ext_args(self,
                      f:          unsafe *Declarations::FunctionDecl,
                      x:          unsafe *Type,
                      @inout out: [unsafe *Type]) -> bool {
        var unsafe *ext = decl_extension_of(f)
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
            if ext->target == &null || ext->target->canonical == &null {
                return false
            }

            if d.unify(
                canon_unqual(ext->target->canonical),
                canon_unqual(x),
                false,
            ) == ImplicitRank::None {
                return false
            }
        } else if !d.bind_from_extension(f, x) {
            return false
        }

        for var i: usize = 0; i < eps.size(); ++i {
            var unsafe *gp = eps[i]
            if gp == &null {
                return false
            }

            var unsafe *b = d.lookup(NameLookup::representative(ext), gp->index)
            if b == &null {
                b = d.lookup(unsafe (ext as unsafe *Decl), gp->index)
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
    pub fn copy_method(self, c_in: unsafe *Type) -> unsafe *Declarations::FunctionDecl {
        var unsafe *c    = canon_unqual(c_in)
        var unsafe *rd   = self.tu.record_decl(c)
        var unsafe *imms = self.sc->ctx->get_imm_table()
        if rd == &null || self.tu.is_tuple(c) || imms == &null {
            return &null
        }

        var unsafe *pd   = self.tu.pattern_of(rd)
        var        cands = cxx::std::vector<unsafe *Decl>()
        self.ml.lookup(
            c,
            DeclName::ident(imms->intern_ident_copy("copy")),
            unsafe &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *m = dyn_cast<Declarations::FunctionDecl>(cands[i])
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
            var unsafe *rt = if (m->return_type->canonical != &null) => (m->return_type->canonical)
                             else => m->return_type
            var unsafe *rrd = self.tu.record_decl(self.tu.as_value(rt))
            var self_typed = m->return_type->kind == TypeKind::SelfType
                || rrd == rd
                || (rrd != &null && pd != &null && self.tu.pattern_of(rrd) == pd)
            if self_typed && self.unmet_extension_bound(m, c) == &null {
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
                                 f: unsafe *Declarations::FunctionDecl,
                                 x: unsafe *Type) -> unsafe *ConstraintExpr {
        return self._extension_bound_rows(f, x, &null, &null)
    }

    /// unmet_extension_bound, with the argument that does not meet the
    /// bound and the bound's interface, both at `x`.
    pub fn unmet_extension_blocker(self,
                                   f: unsafe *Declarations::FunctionDecl,
                                   x: unsafe *Type) -> ImplBlocker {
        var out = ImplBlocker{}
        out.bound = self._extension_bound_rows(f, x, &null, unsafe &out)
        return out
    }

    /// unmet_extension_bound, appending the row of each bound met to `out`
    /// when it is not null, and naming the unmet bound's argument and
    /// interface in `fail` when it is not null.
    priv fn _extension_bound_rows(self,
                                  f:    unsafe *Declarations::FunctionDecl,
                                  x:    unsafe *Type,
                                  out:  unsafe *cxx::std::vector<unsafe *ConformanceRow>,
                                  fail: unsafe *ImplBlocker) -> unsafe *ConstraintExpr {
        var unsafe *ext = decl_extension_of(unsafe (f as unsafe *Decl))
        if ext == &null || x == &null || x->is_dependent() {
            return &null
        }

        var unsafe *xdd                             = unsafe (ext as unsafe *Decl)
        var        bounds: [unsafe *ConstraintExpr]
        self._impl_bounds(decl_requires_clause(xdd), unsafe &bounds)
        if bounds.size() == 0 {
            return &null
        }

        var args: [unsafe *Type]
        if !self._ext_args(f, x, &args) {
            return &null
        }

        var eps = decl_generic_params(xdd)
        var d   = Deduction(self.sc, &null)
        for var i: usize = 0; i < eps.size() && i < args.size(); ++i {
            if eps[i] != &null {
                d.bind(xdd, eps[i]->index, args[i])
            }
        }

        for var i: usize = 0; i < bounds.size(); ++i {
            var unsafe *b  = bounds[i]
            var unsafe *gp = self._param_named(b, xdd)
            if gp == &null || gp->is_pack || b->rhs == &null || b->rhs->canonical == &null {
                continue
            }

            var arg: unsafe *Type = &null
            for var j: usize = 0; j < eps.size() && j < args.size(); ++j {
                if eps[j] == gp {
                    arg = canon_unqual(args[j])
                }
            }

            var unsafe *iface = canon_unqual(b->rhs->canonical)
            if iface->is_dependent() {
                var unsafe *si = d.substitute(iface)
                iface = if (si != &null) => (canon_unqual(si)) else => &null
            }

            if arg == &null || iface == &null || arg->is_dependent() || iface->is_dependent() {
                continue
            }

            var unsafe *row = self.conforms(arg, iface)
            if row == &null || !row->ok {
                if fail != &null {
                    fail->x     = arg
                    fail->iface = iface
                }

                return b
            }

            if out != &null {
                var have = false
                for var k: usize = 0; k < out->size(); ++k {
                    if (*out)[k] == row {
                        have = true
                    }
                }

                if !have {
                    out->push_back(row)
                }
            }
        }

        return &null
    }

    /// The member of `x` that implements requirement `m` of `iface`, or
    /// null. Every candidate member lookup finds is a decl the row could
    /// forward to; the one whose signature is `m`'s exactly wins.
    priv fn _implementation(self,
                            x:     unsafe *Type,
                            iface: unsafe *Type,
                            idecl: unsafe *Declarations::InterfaceDecl,
                            m:     unsafe *Declarations::FunctionDecl) -> unsafe *Decl {
        if m == &null || m->is_poisoned() {
            return &null
        }

        if decl_is_ctor_requirement(m) {
            return self._ctor_implementation(x, iface, idecl, m)
        }

        var cands = cxx::std::vector<unsafe *Decl>()
        self.ml.lookup(x, self._name_of(m), unsafe &cands)
        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *f = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() {
                continue
            }

            if self._owned_by_interface(unsafe (f as unsafe *Decl)) { // a bound's own requirement, never a witness.
                continue
            }

            if !self._signature_matches(f, m, x, iface, idecl) {
                continue
            }

            // A member of an extension whose bounds `x` does not meet does
            // not exist for `x`: `extend <T impl I> Box<T> impl I` makes
            // `Box<A>` an `I` only where `A` is one.
            if self.unmet_extension_bound(f, x) != &null {
                continue
            }

            // An extension this TU does not import implements nothing here
            // (the extension-visibility rule); kept for the diagnostic.
            if !self._sees(unsafe (f as unsafe *Decl)) {
                if self._hidden == &null {
                    self._hidden = NameLookup::representative(
                        unsafe (f as unsafe *Decl),
                    )
                }

                continue
            }

            return NameLookup::representative(unsafe (f as unsafe *Decl))
        }

        // Member lookup does not return an extension this TU does not
        // import, so the skip above never sees it: ask for the hidden
        // extension's members directly, or the miss reads as a signature
        // mismatch instead of "import its module here".
        if self._hidden == &null {
            var hid = cxx::std::vector<unsafe *Decl>()
            self.ml.hidden_extension_members(x, self._name_of(m), unsafe &hid)
            for var j: usize = 0; j < hid.size(); ++j {
                var unsafe *hf = dyn_cast<Declarations::FunctionDecl>(hid[j])
                if hf == &null || hf->is_poisoned() {
                    continue
                }

                if self._signature_matches(hf, m, x, iface, idecl) {
                    self._hidden = NameLookup::representative(
                        unsafe (hf as unsafe *Decl),
                    )

                    break
                }
            }
        }

        // The Copyable lang item's `copy` on a type with no member of that
        // name at all: a `copy` of another shape stays the type's own
        // (`x.copy()` binds to it), so it is not replaced here either.
        if cands.size() == 0 && self._hidden == &null && self._is_copyable_slot(x, idecl, m) {
            return m
        }

        return self._native_implementation(x, iface, idecl, m)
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
                                   x:     unsafe *Type,
                                   iface: unsafe *Type,
                                   idecl: unsafe *Declarations::InterfaceDecl,
                                   m:     unsafe *Declarations::FunctionDecl) -> unsafe *Decl {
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

        var unsafe *c = self._canon(x)
        if c == &null {
            return &null
        }

        var unsafe *want = self._builtin_op_result(k, self._arity(m), c)
        if want == &null && k == TokenKind::OpEqualEqual && self._arity(m) == 1 {
            var unsafe *rd = self.tu.record_decl(c)
            if rd != &null && decl_is_imported(NameLookup::representative(rd)) {
                want = self.tu.builtin(BuiltinKind::Bool)
            }
        }

        if want == &null {
            return &null
        }

        for var i: usize = 0; i < m->params.size(); ++i {
            var unsafe *mp = m->params[i]
            if mp == &null || mp->is_self {
                continue
            }

            if self._as_conformer(mp->type_, x, iface, idecl, m, m) != c {
                return &null
            }
        }

        var unsafe *got = self._canon(
            self._as_conformer(m->return_type, x, iface, idecl, m, m),
        )

        if self.tu.is_builtin(want, BuiltinKind::Void) {
            return if (got == &null || self.tu.is_builtin(got, BuiltinKind::Void)) => (m)
                   else => &null
        }

        return if (got != &null && got == self._canon(want)) => (m) else => &null
    }

    /// The result of builtin operator `k` on `c` with `arity` operands
    /// besides the receiver, each a `c`, or null when `c` has no such
    /// operator built in: OperatorTyping's builtin rules, restricted to
    /// what the emitted C++ computes as Kairo does. `void` for a compound
    /// assignment, which a builtin has when its binary operator gives back
    /// `c`. Not granted: a float's `%` and `<=>` (no C++ form gives
    /// Kairo's answer), `^^`, `byte` beyond `==`, `++`/`--`, and any
    /// operator but `==` on a float the library implements as a class
    /// (`f8e4m3`, `f8e5m2`, `f256`, `f512`), which has no C++ operator for
    /// the witness to call.
    priv fn _builtin_op_result(self, k: TokenKind, arity: usize, c: unsafe *Type) -> unsafe *Type {
        var bk = OperatorFacts::compound_base(k)
        if bk != TokenKind::TkUnknown {
            if arity != 1 || self._builtin_op_result(bk, 1, c) != c {
                return &null
            }

            return self.tu.builtin(BuiltinKind::Void)
        }

        var kind = self.tu.kind_of(c)
        var ptr  = kind == BuiltinKind::COUNT && self.tu.pointee(c) != &null
        if kind == BuiltinKind::COUNT && !ptr {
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
            var eq = self.tu.is_numeric(c) || flag || chr || ptr || kind == BuiltinKind::Byte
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

            var a = cxx::std::vector<unsafe *Type>()
            return self.tu.lang_record(WellKnownType::Ordering, unsafe &a)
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
        var on_int = k == TokenKind::OpPercent
            || k == TokenKind::OpLessLess
            || k == TokenKind::OpGreaterGreater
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
                              x:     unsafe *Type,
                              idecl: unsafe *Declarations::InterfaceDecl,
                              m:     unsafe *Declarations::FunctionDecl) -> bool {
        var unsafe *hd = self.sc->well_known->get(WellKnownType::Hash)
        if hd == &null
            || NameLookup::representative(hd) != NameLookup::representative(
                unsafe (idecl as unsafe *Decl),
            ) {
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

        if self.tu.decl_name(unsafe (m as unsafe *Decl)) != "hash" {
            return false
        }

        // A pointer has no extension scope to carry a `hash` (Speller has no
        // scope name for `extend <T> *T`), so its address is its hash.
        if self.tu.pointee(self._canon(x)) != &null {
            return true
        }

        var unsafe *rd = self.tu.record_decl(self._canon(x))
        return rd != &null && decl_is_imported(NameLookup::representative(rd))
    }

    /// The Copyable lang item's `fn copy(const self) -> Self` on a COPY
    /// type: met by the copy constructor, which the witness runs
    /// (`return *self`), so every COPY type is duplicated through the one
    /// bound with no `copy` written. The requirement stands as the witness,
    /// as the Hash lang item's `hash` does on a pointer.
    priv fn _is_copyable_slot(self,
                              x:     unsafe *Type,
                              idecl: unsafe *Declarations::InterfaceDecl,
                              m:     unsafe *Declarations::FunctionDecl) -> bool {
        if !self._is_copy_requirement(idecl, m) {
            return false
        }

        var unsafe *c = self._canon(x)
        return c != &null && self._is_copy_type(c)
    }

    /// Requirement `m` of `idecl` is the Copyable lang item's `copy`.
    priv fn _is_copy_requirement(self,
                                 idecl: unsafe *Declarations::InterfaceDecl,
                                 m:     unsafe *Declarations::FunctionDecl) -> bool {
        if m == &null || idecl == &null || m->is_operator {
            return false
        }

        if !self._is_lang(
            unsafe (idecl as unsafe *Decl),
            WellKnownType::Copyable,
        ) {
            return false
        }

        return m->is_method()
            && m->is_const()
            && self._arity(m) == 0
            && m->generic_params.size() == 0
            && self.tu.decl_name(unsafe (m as unsafe *Decl)) == "copy"
    }

    /// `c` is a COPY type a value of which can be made from another: its
    /// lifecycle category is Copy and its copy constructor is not dropped
    /// at this instance. An array is not one: it is no value, and is built
    /// from a list literal only.
    priv fn _is_copy_type(self, c: unsafe *Type) -> bool {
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
                                  x:     unsafe *Type,
                                  iface: unsafe *Type,
                                  ta:    unsafe *Declarations::TypeAliasDecl,
                                  out:   unsafe *(unsafe *Type)) -> unsafe *Decl {
        var        d  = Deduction(self.sc, &null)
        var unsafe *t = d.assoc_witness(x, iface, ta)
        if t == &null || isa<AssocType>(canon_unqual(t)) {
            return &null
        }

        *out = t
        // The alias, when x declares one (a default has none): codegen
        // spells the type either way, the decl is for the report's note.
        var        cands = cxx::std::vector<unsafe *Decl>()
        var unsafe *imms = self.sc->ctx->get_imm_table()
        self.ml.lookup(
            x,
            DeclName::ident(imms->intern_ident_copy(self.tu.decl_name(ta))),
            unsafe &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *a = dyn_cast<Declarations::TypeAliasDecl>(cands[i])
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
                              t:           unsafe *Type,
                              ta:          unsafe *Declarations::TypeAliasDecl,
                              x:           unsafe *Type,
                              iface:       unsafe *Type,
                              @inout rows: cxx::std::vector<unsafe *ConformanceRow>) -> bool {
        if t->is_dependent() && ta->generic_params.size() > 0 {
            return true
        }

        var ready = true
        var none  = cxx::std::vector<unsafe *Type>()
        var bs = Substitution(self.sc).clause_bounds(
            ta,
            x,
            iface,
            unsafe &none,
            unsafe &ready,
        )

        for var i: usize = 0; i < bs.size(); ++i {
            var unsafe *bt = canon_unqual(bs[i])
            if bt->is_dependent() {
                continue
            }

            var unsafe *r = self.conforms(canon_unqual(t), bt)
            if r != &null && !r->ok {
                return false
            }

            // A generic row's dependent supply (`Item = Wrap<N>`) is no row of
            // its own: its instances' rows are, when they are formed.
            if r != &null && !t->is_dependent() {
                rows.push_back(r)
            }
        }

        return true
    }

    /// The constructor of `x` that meets constructor requirement `m`, or
    /// null. Looked up as CallTyping's `_ctor_call` looks up `X(args)`: X's
    /// OWN table under DeclName::ctor(), never member lookup, whose walk
    /// reaches a base's constructors and no extension can add one. A record
    /// that declares none has the implicit default constructor `X()` types
    /// against; the record itself stands for it, so the row is complete. A
    /// builtin has no constructor to call (`i32()` is SC037E), and so
    /// meets none.
    priv fn _ctor_implementation(self,
                                 x:     unsafe *Type,
                                 iface: unsafe *Type,
                                 idecl: unsafe *Declarations::InterfaceDecl,
                                 m:     unsafe *Declarations::FunctionDecl) -> unsafe *Decl {
        var unsafe *c = self._canon(x)
        if c == &null {
            return &null
        }

        if m->transfer != Declarations::TransferKind::NotTransfer {
            return self._transfer_implementation(c, m)
        }

        if !isa<RecordType>(c) {
            return &null
        }

        var unsafe *d = self.tu.record_decl(c)
        if d == &null || isa<Declarations::InterfaceDecl>(d) {
            return &null
        }

        var unsafe *dc = NameLookup::context_of(self.sc->body_of(d)) // an unfilled instance has an empty table; its body's.
        var cands: [unsafe *Decl]
        if dc != &null {
            var cell = self.sc->lookup.in_context(dc, DeclName::ctor())
            if cell.found() {
                for var i: usize = 0; i < cell.cell->size(); ++i {
                    cands.push(cell.cell->get(i))
                }
            }
        }

        if cands.size() == 0 {
            if self._arity(m) == 0 {
                return NameLookup::representative(d)
            }

            return &null
        }

        for var i: usize = 0; i < cands.size(); ++i {
            var unsafe *f = dyn_cast<Declarations::FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() || f->adt_role != Declarations::AdtRole::None {
                continue
            }

            if self._ctor_matches(f, m, c, iface, idecl) {
                return NameLookup::representative(unsafe (f as unsafe *Decl))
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
    priv fn _transfer_implementation(self,
                                     c: unsafe *Type,
                                     m: unsafe *Declarations::FunctionDecl) -> unsafe *Decl {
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

        var unsafe *d = self.tu.record_decl(c)
        if d != &null {
            return NameLookup::representative(d)
        }

        return unsafe (m as unsafe *Decl)
    }

    /// _signature_matches for a constructor: no receiver constness and no
    /// return type to compare, and a generic record's parameters in the
    /// candidate bound from `x`, as `Box<i32>(n)` binds them.
    priv fn _ctor_matches(self,
                          f:     unsafe *Declarations::FunctionDecl,
                          m:     unsafe *Declarations::FunctionDecl,
                          x:     unsafe *Type,
                          iface: unsafe *Type,
                          idecl: unsafe *Declarations::InterfaceDecl) -> bool {
        if f->generic_params.size() != m->generic_params.size() {
            return false
        }

        if f->params.size() != m->params.size() {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var unsafe *fp = f->params[i]
            var unsafe *mp = m->params[i]
            if fp == &null || mp == &null {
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
    priv fn _as_ctor_param(self,
                           t: unsafe *Type,
                           f: unsafe *Declarations::FunctionDecl,
                           x: unsafe *Type) -> unsafe *Type {
        var unsafe *c = self._canon(t)
        if c == &null || !c->is_dependent() {
            return c
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(x)
        var unsafe *frep = NameLookup::representative(
            unsafe (f as unsafe *Decl),
        )

        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var unsafe *gp = f->generic_params[i]
            if gp == &null {
                continue
            }

            d.bind(
                frep,
                gp->index,
                self.sc->types->generic_param(frep, gp->index, gp->is_pack),
            )
        }

        var unsafe *s = d.substitute(c)
        return if (s != &null) => (canon_unqual(s)) else => c
    }

    /// Parameters after the receiver.
    priv fn _arity(self, m: unsafe *Declarations::FunctionDecl) -> usize {
        var n: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            if m->params[i] != &null && !m->params[i]->is_self {
                n += 1
            }
        }

        return n
    }

    priv fn _signature_matches(self,
                               f:     unsafe *Declarations::FunctionDecl,
                               m:     unsafe *Declarations::FunctionDecl,
                               x:     unsafe *Type,
                               iface: unsafe *Type,
                               idecl: unsafe *Declarations::InterfaceDecl) -> bool {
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

        for var i: usize = 0; i < f->params.size(); ++i {
            var unsafe *fp = f->params[i]
            var unsafe *mp = m->params[i]
            if fp == &null || mp == &null {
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

            if self._as_candidate(fp->type_, f, x) != self._as_conformer(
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

        return self._as_candidate(f->return_type, f, x) == self._as_conformer(
            m->return_type,
            x,
            iface,
            idecl,
            m,
            f,
        )
    }

    /// Candidate `f`'s type `t` as reached through `x`: a generic
    /// extension's parameters bound from `x` (its target unified with it),
    /// `f`'s own parameters left as themselves. Top-level cv dropped.
    priv fn _as_candidate(self,
                          t: unsafe *Type,
                          f: unsafe *Declarations::FunctionDecl,
                          x: unsafe *Type) -> unsafe *Type {
        var unsafe *c = self._canon(t)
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
        if decl_extension_of(unsafe (f as unsafe *Decl)) == &null
            && isa<RecordType>(canon_unqual(x)) {
            d.bind_from_record(canon_unqual(x))
        }

        var unsafe *frep = NameLookup::representative(
            unsafe (f as unsafe *Decl),
        )

        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var unsafe *gp = f->generic_params[i]
            if gp == &null {
                continue
            }

            d.bind(
                frep,
                gp->index,
                self.sc->types->generic_param(frep, gp->index, gp->is_pack),
            )
        }

        var unsafe *s = d.substitute(c)
        return if (s != &null) => (canon_unqual(s)) else => c
    }

    /// Requirement type `t` as conformer `x` sees it: the interface's own
    /// parameters bound to `iface`'s arguments, a GENERIC requirement's own
    /// parameters to candidate `f`'s by position (`fn <U> put(u: U)` and
    /// `fn <V> put(v: V)` are one signature), then `Self` replaced by `x`.
    /// Top-level cv dropped, as for any signature compare.
    priv fn _as_conformer(self,
                          t:     unsafe *Type,
                          x:     unsafe *Type,
                          iface: unsafe *Type,
                          idecl: unsafe *Declarations::InterfaceDecl,
                          m:     unsafe *Declarations::FunctionDecl,
                          f:     unsafe *Declarations::FunctionDecl) -> unsafe *Type {
        var unsafe *c = self._canon(t)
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
            c = d.replace_self(c, unsafe (idecl as unsafe *Decl), x, true)
        }

        if c->is_dependent() {
            d.bind_from_record(iface)
            var unsafe *mrep = NameLookup::representative(
                unsafe (m as unsafe *Decl),
            )

            var unsafe *frep = NameLookup::representative(
                unsafe (f as unsafe *Decl),
            )

            for var i: usize = 0; i < m->generic_params.size(); ++i {
                var unsafe *gp = m->generic_params[i]
                if gp == &null {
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

            var unsafe *s = d.substitute(c)
            if s != &null {
                c = s
            }
        }

        return canon_unqual(
            d.replace_self(c, unsafe (idecl as unsafe *Decl), x),
        )
    }

    priv fn _canon(self, t: unsafe *Type) -> unsafe *Type {
        if t == &null {
            return &null
        }

        var unsafe *c = t->canonical
        if c == &null {
            c = t
        }

        return canon_unqual(c)
    }

    /// The requirement's name in THIS TU's imm space: the interface may be
    /// another file's, and MemberLookup keys identifiers by the asking TU.
    /// An operator's name is its table key, which carries no fixity marker:
    /// `op l++` and `op r++` are one name, told apart by _signature_matches.
    priv fn _name_of(self, m: unsafe *Declarations::FunctionDecl) -> DeclName {
        if m->is_operator {
            return op_decl_name(m)
        }

        var unsafe *imms = self.sc->ctx->get_imm_table()
        return DeclName::ident(
            imms->intern_ident_copy(
                self.tu.decl_name(unsafe (m as unsafe *Decl)),
            ),
        )
    }

    /// ## bounds

    /// Every `impl` conjunct of `e`, in clause order (RequiresDesugar hoisted
    /// the inline bounds in; ConstraintExtraction splits it the same way).
    priv fn _impl_bounds(self, e: unsafe *Expr, out: unsafe *[unsafe *ConstraintExpr]) {
        var cs = cxx::std::vector<unsafe *ConstraintExpr>()
        constraint_conjuncts(e, unsafe &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if !cs[i]->is_derives() {
                out->push(cs[i])
            }
        }
    }

    /// The generic parameter of `owner` that conjunct `c` constrains, or
    /// null (a conjunct on an enclosing record's parameter).
    priv fn _param_named(self,
                         c:     unsafe *ConstraintExpr,
                         owner: unsafe *Decl) -> unsafe *Declarations::GenericParamDecl {
        var unsafe *id = dyn_cast<NamedIdentExpr>(c->lhs)
        if id == &null {
            return &null
        }

        var unsafe *gp = dyn_cast<Declarations::GenericParamDecl>(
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
    priv fn _assoc_bound_arg(self,
                             c:     unsafe *ConstraintExpr,
                             owner: unsafe *Decl,
                             e:     unsafe *InstanceEntry) -> unsafe *Type {
        if !isa<ChainExpr>(self.tu.strip_parens(c->lhs)) {
            return &null
        }

        var d   = Deduction(self.sc, &null)
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size() && i < e->args.size(); ++i {
            if gps[i] != &null {
                d.bind(owner, gps[i]->index, e->args[i])
            }
        }

        var unsafe *x = self._bound_arg(c, unsafe &d)
        if x == &null || x->is_dependent() {
            return &null
        }

        return x
    }

    /// The bound's interface at instance `e`: `T impl Container<U>` with
    /// U bound to e's argument.
    priv fn _bound_iface(self,
                         c:     unsafe *ConstraintExpr,
                         owner: unsafe *Decl,
                         e:     unsafe *InstanceEntry) -> unsafe *Type {
        if c->rhs == &null || c->rhs->canonical == &null {
            return &null
        }

        var unsafe *t = canon_unqual(c->rhs->canonical)
        if !t->is_dependent() {
            return t
        }

        var d   = Deduction(self.sc, &null)
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size() && i < e->args.size(); ++i {
            if gps[i] == &null {
                continue
            }

            d.bind(owner, gps[i]->index, e->args[i])
        }

        var unsafe *s = d.substitute(t)
        return if (s != &null) => (canon_unqual(s)) else => &null
    }

    /// Base interface `base`, written in a `derives` edge of `derived`'s
    /// declaration, at `derived`'s arguments.
    priv fn _through_iface(self, base: unsafe *Type, derived: unsafe *Type) -> unsafe *Type {
        if !base->is_dependent() {
            return base
        }

        var d = Deduction(self.sc, &null)
        d.bind_from_record(derived)
        var unsafe *s = d.substitute(base)
        return if (s != &null) => (canon_unqual(s)) else => base
    }

    priv fn _iface_decl(self, iface: unsafe *Type) -> unsafe *Declarations::InterfaceDecl {
        if iface == &null || !isa<RecordType>(iface) {
            return &null
        }

        var unsafe *d = NameLookup::representative(
            self.tu.pattern_of(cast<RecordType>(iface)->decl),
        )

        return dyn_cast<Declarations::InterfaceDecl>(d)
    }

    priv fn _owned_by_interface(self, d: unsafe *Decl) -> bool {
        if d->semantic_dc == &null {
            return false
        }

        var unsafe *home = (d->semantic_dc)->owner_decl()
        return home != &null && isa<Declarations::InterfaceDecl>(home)
    }

    /// ## the diagnostic

    /// `scale`, or `op +=` for an operator: an operator's name token is its
    /// operator token, which decl_name cannot spell as an identifier.
    priv fn _req_name(self, m: unsafe *Declarations::FunctionDecl) -> string {
        if !m->is_operator {
            return self.tu.decl_name(unsafe (m as unsafe *Decl))
        }

        var unsafe *ctx = NameLookup::ctx_of(unsafe (m as unsafe *Decl))
        var        s    = "op "
        for var i: usize = 0; i < m->op_token.size(); ++i {
            s += ctx->get_spelling(m->op_token[i])
        }

        return s
    }

    /// `Counter(i32, Counter)`: constructor requirement `m` as conformer
    /// `x` would declare it, Self and the interface's parameters replaced.
    priv fn _ctor_spelling(self,
                           m:     unsafe *Declarations::FunctionDecl,
                           x:     unsafe *Type,
                           iface: unsafe *Type,
                           idecl: unsafe *Declarations::InterfaceDecl) -> string {
        var s        = self.tu.str(x) + "("
        var k: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            var unsafe *p = m->params[i]
            if p == &null || p->is_self {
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

    /// `e`, when given, is the instance whose bound failed: a reached one
    /// gets its instantiation chain (chain_notes).
    priv fn _report(self,
                    at:    SourceRange,
                    b:     unsafe *ConstraintExpr,
                    x:     unsafe *Type,
                    iface: unsafe *Type,
                    row:   unsafe *ConformanceRow,
                    e:     unsafe *InstanceEntry = &null) {
        var xs                                          = self.tu.str(x)
        var is                                          = self.tu.str(iface)
        var missing                                     = ""
        var req:    unsafe *Declarations::FunctionDecl  = &null
        var areq:   unsafe *Declarations::TypeAliasDecl = &null
        if row != &null {
            var decls: [unsafe *Decl]
            var srcs:  [unsafe *Type]
            self._reqs(
                cast<Declarations::InterfaceDecl>(row->iface_decl),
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

                var unsafe *ta = dyn_cast<Declarations::TypeAliasDecl>(decls[i])
                if ta != &null {
                    areq = ta
                    break
                }
            }

            for var i: usize = 0; areq == &null && i < row->witnesses.size() && i < decls.size(); ++i {
                if row->witnesses[i] != &null {
                    continue
                }

                var unsafe *f = dyn_cast<Declarations::FunctionDecl>(decls[i])
                if f == &null {
                    continue
                }

                req     = f
                missing = self._req_name(req)
                break
            }
        }

        if row != &null && row->clash != &null {
            self._report_clash(at, b, xs, is, row, e)
            return
        }

        if areq != &null {
            var        an   = self.tu.decl_name(unsafe (areq as unsafe *Decl))
            var        dd   = Deduction(self.sc, &null)
            var unsafe *sup = dd.assoc_witness(x, row->iface, areq)
            if sup != &null && !isa<AssocType>(canon_unqual(sup)) {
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

                if e != &null {
                    self.chain_notes(unsafe &bd, e)
                }

                bd.emit()
                return
            }

            // Two interfaces x declares each give the inherited requirement a
            // default, and they differ: which one applies would depend on the
            // path (interfaces.md, Associated types and inheritance), so none
            // does. x has to say.
            var dtys   = cxx::std::vector<unsafe *Type>()
            var dnodes = cxx::std::vector<unsafe *Type>()
            var dins   = cxx::std::vector<unsafe *Decl>()
            dd.derived_defaults(x, areq, unsafe &self.ml, &dtys, &dnodes, &dins)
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
                    self.chain_notes(unsafe &cd, e)
                }

                cd.emit()
                return
            }

            // Declared, but not in the requirement's shape: a generic
            // associated type needs a generic alias of its arity, and a plain
            // one a plain alias.
            var        acands = cxx::std::vector<unsafe *Decl>()
            var unsafe *aimms = self.sc->ctx->get_imm_table()
            self.ml.lookup(
                x,
                DeclName::ident(aimms->intern_ident_copy(an)),
                unsafe &acands,
            )

            for var i: usize = 0; i < acands.size(); ++i {
                var unsafe *al = dyn_cast<Declarations::TypeAliasDecl>(
                    acands[i],
                )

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
                    self.chain_notes(unsafe &sd, e)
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

            if areq->aliased != &null && row->declared == &null {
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
                self.chain_notes(unsafe &ad, e)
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
                row->iface,
                cast<Declarations::InterfaceDecl>(row->iface_decl),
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
        } else if missing.size() > 0 && row->hidden != &null && self._sees(row->hidden) {
            // Hidden by its visibility, not by an import (_witness_access_ok).
            var unsafe *hr = row->hidden
            var unsafe *hf = cast<Declarations::FunctionDecl>(hr)
            var        hn  = self._req_name(hf)
            var b2 = self.sc->diag->report(
                DiagID::SC162E,
                at.start,
                f"'{xs}' does not conform to '{is}': its '{hn}' is not public, and its file declares no 'impl {is}'",
            )

            b2.first(at)
            if b != &null {
                b2.note(b->range.start, f"required by this bound")->child_first(
                    b->range,
                )
            }

            if req != &null {
                b2.note(req->range.start, req_note)->child_first(req->range)
            }

            var hat = if (hf->is_operator && hf->op_token.size() > 0) => (hf->op_token[0].range)
                      else => decl_name_tok(hr).range
            b2.note(
                hat.start,
                f"'{hn}' is declared here: a private or protected member implements a requirement only for an 'impl' declared in its own file",
            )->child_first(hat)
            var written = hr->visibility_range()
            if written.is_valid() {
                b2.fix(written, "pub", f"make '{hn}' public")
            }

            if e != &null {
                self.chain_notes(unsafe &b2, e)
            }

            b2.emit()
            return
        } else if missing.size() > 0 && row->hidden != &null {
            msg = f"'{xs}' does not conform to '{is}' here: '{missing}' is implemented by an extension this file does not import"
        } else if missing.size() > 0 {
            msg = f"'{xs}' does not conform to '{is}': no member '{missing}' with the requirement's signature"
        }

        var d = self.sc->diag->report(DiagID::SC162E, at.start, msg.copy())
        d.first(at)
        if b != &null {
            d.note(b->range.start, f"required by this bound")->child_first(
                b->range,
            )
        }

        if req != &null {
            d.note(req->range.start, req_note)->child_first(req->range)
            var copy_req = self._is_copy_requirement(
                cast<Declarations::InterfaceDecl>(row->iface_decl),
                req,
            )

            if copy_req {
                self._note_not_copyable(unsafe &d, at, x, xs, is)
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

        var unsafe *hx = if (row->hidden != &null) => (decl_extension_of(row->hidden)) else => &null
        if missing.size() > 0 && hx != &null && hx->gate != &null {
            // A conditional extension: what is missing is a declaration of
            // the path its clause asks about, not an import of its file.
            var need = ""
            for var gi: usize = 0; gi < hx->gate->paths.size(); ++gi {
                if gi > 0 {
                    need += "', '"
                }

                need += hx->gate->paths[gi]
            }

            d.note(
                row->hidden->range.start,
                f"this extension member implements it only in a file that declares '{need}'; this file does not",
            )->child_first(row->hidden->range)
        } else if missing.size() > 0 && row->hidden != &null {
            d.note(
                row->hidden->range.start,
                "this extension member implements it, in a file this one does not import; import its module here to use the conformance",
            )->child_first(row->hidden->range)
        }

        if e != &null {
            self.chain_notes(unsafe &d, e)
        }

        d.emit()
    }

    /// Why `x` does not meet the Copyable lang item, on `d`: it has a
    /// `copy` of another shape, which stands in place of its copy
    /// constructor; or it is an array; or it is not a COPY type, and then
    /// the method to declare is named.
    priv fn _note_not_copyable(self,
                               d:        unsafe *DiagBuilder,
                               at:       SourceRange,
                               x:        unsafe *Type,
                               const xs: string,
                               const is: string) {
        var        cands = cxx::std::vector<unsafe *Decl>()
        var unsafe *imms = self.sc->ctx->get_imm_table()
        self.ml.lookup(
            x,
            DeclName::ident(imms->intern_ident_copy("copy")),
            unsafe &cands,
        )

        // A `copy` the instance does not have (_dropped_from, or a member
        // of an extension whose bound it does not meet) is no declaration
        // of the wrong shape: the type is merely not copyable.
        var own:  unsafe *Decl = &null
        var gated              = ImplBlocker{}
        for var i: usize = 0; i < cands.size() && own == &null; ++i {
            var unsafe *cf = dyn_cast<Declarations::FunctionDecl>(cands[i])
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

        var unsafe *c = self._canon(x)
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
    /// TU sees and that differs from the table's (ConformanceRow::clash):
    /// one conformance with two implementations, which no TU's C++ can hold
    /// both of (one witness specialization per conformance, ODR).
    priv fn _report_clash(self,
                          at:       SourceRange,
                          b:        unsafe *ConstraintExpr,
                          const xs: string,
                          const is: string,
                          row:      unsafe *ConformanceRow,
                          e:        unsafe *InstanceEntry) {
        var unsafe *other = row->clash
        var d = self.sc->diag->report(
            DiagID::SC163E,
            at.start,
            f"'{xs}' conforms to '{is}' through a different implementation here than elsewhere in the program; a conformance has one implementation",
        )

        d.first(at)
        if b != &null {
            d.note(b->range.start, f"required by this bound")->child_first(
                b->range,
            )
        }

        for var i: usize = 0; i < row->witnesses.size() && i < other->witnesses.size(); ++i {
            var unsafe *mine   = row->witnesses[i]
            var unsafe *theirs = other->witnesses[i]
            if mine == &null || theirs == &null || self._entity(mine) == self._entity(theirs) {
                continue
            }

            d.note(
                mine->range.start,
                "this implementation is the one visible here",
            )->child_first(mine->range)

            d.note(
                theirs->range.start,
                "this one implements it for another file of the program",
            )->child_first(theirs->range)
            break
        }

        if e != &null {
            self.chain_notes(unsafe &d, e)
        }

        d.emit()
    }
}
