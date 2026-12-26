/// --- The Kairo Project ----------------------------- Sema/Type/Call.k --- ///
///
/// `callee(args)`: what the callee denotes, the candidate set that
/// gives, the arguments against it, and the result type.
///
///   \detail
///     Callee shapes, in the order they are recognised:
///
///       name            bound function        -> one candidate
///                       overload set          -> the cell
///                       type decl             -> constructor call
///                       value with fn type    -> call through a fn pointer
///       chain           last step is a method / set -> candidates with the
///                       chain's receiver
///                       last step is a type   -> constructor call
///                       otherwise a value     -> call through a fn pointer
///       Type<Args>      explicit instance     -> constructor on the instance
///       anything else   its type must be a fn pointer
///
///     Arguments are typed BEFORE resolution, except untyped literals, which
///     are ranked by shape and typed AFTER selection with the parameter type
///     (§5). Named arguments need a parser node; see the spec.
///
///   \par The `&` marker (AST/ParamMode.k)
///     `&x` in argument position is UnaryOperatorExpr(OpAmp, x): the parser
///     does not know the callee and cannot decide whether it is address-of
///     or the `@inout` marker. Nothing strips it before selection, and an
///     implementation that did would break every pointer argument in the
///     language. Instead arg_info records the operand's view alongside the
///     address-of view; OverloadResolution reads the operand's view against
///     an `@inout` parameter and the address-of view against everything
///     else; and finish_call_args, once the parameter is known, rewrites the
///     `&x` node to the operand's type (an lvalue) and sets is_mode_marker
///     so codegen emits the operand bare. An UNMARKED argument to `@inout`
///     binds with a warning (migration tolerance); the marker will become
///     required.
///
///     The one write to the tree outside `type_`: promoting a candidate cell
///     to the selected decl on the callee (NamedIdentExpr::resolved_decl or
///     Step::resolved_decl), which is the "cell -> decl: inference" line of
///     hard invariant #7. Plus the marker rewrite above, which is the one
///     place a memoized expression type is overwritten, and only after
///     selection, which is the only point the answer exists.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::Context::SymbolTable::DeclName
import AST::Context::SymbolTable::OverloadCell
import AST::DeclFacts::{
    argument_value_type,
    decl_extension_of,
    decl_generic_params,
    decl_has_no_instance,
    decl_is_cxx_handoff,
    decl_is_imported,
    decl_requires_clause,
    is_global_storage,
    is_mutable_lref,
    pack_pattern,
    param_type_pack_param,
    peel_ref,
}
import AST::ExprFacts::{
    called_generic_closure,
    const_lvalue,
    explicit_canon_args,
    if_of_lvalues,
    member_path,
    runtime_array_of,
    strip_parens,
}
import AST::LangItems::{
    ALLOC_FN_OVERLOADS,
    AllocFn,
    LangAttrs,
    LowerTargets,
    PreambleHelper,
    WellKnownType,
    alloc_fn_name,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    QUAL_CONST,
    RecordType,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
    is_reserved_lane_name,
}
import AST::Node::Casting::{
    cast,
    cast_present,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    GenericParamDecl,
    InterfaceDecl,
    ModuleDecl,
    ParamDecl,
    TransferKind,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    ConstraintExpr,
    FinalizeKind,
    IfExpr,
    ListLiteralExpr,
    NamedArgExpr,
    NamedInitializerExpr,
    PackExpansionExpr,
    ParenExpr,
    SizeOfExpr,
    SubscriptExpr,
    TypeCastExpr,
    TypeTraitExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    PackExpansionType,
    TypeOfType,
    VariadicPackType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::ListBuilder
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::{
    named_declared_here,
    type_declared_here,
}
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::script_top_var
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::ConstEval::ConstEval
import Sema::Check::EffectPropagation::{
    panic_gen_handle,
    panic_yield_canonical,
}
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Foreign::MacroConst::CTypes::{
    c_alias_value,
    expr_written_type,
}
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::NameLookup::SemaLookupResult
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::AtomicMethod::{
    ORDER_SEQ_CST,
    atomic_exchanges,
    atomic_failure,
    atomic_needs,
    atomic_params,
    atomic_refuses,
    atomic_values,
    memory_order_of,
}
import Sema::Type::BindingWriteScan::BindingWriteScan
import Sema::Type::Conversion::ImplicitRank
import Sema::Type::GenericBodyUse::{
    BodyUse,
    GenericBodyUseScan,
    mentions,
}
import Sema::Type::LaneForm::{
    LaneForm,
    LaneFormKind,
}
import Sema::Type::LaneRules::LaneOps
import Sema::Type::Member::{
    ChainInfo,
    SUB_RECV,
    SUB_SOFT,
}
import Sema::Type::NullnessFlow::{
    NULL_READ_NARROWED,
    NULL_READ_REFUSED,
    NullWhy,
    null_scan_const_method,
}
import Sema::Type::OverloadResolution::{
    ARG_C_VARARG,
    ARG_PACK_TAIL,
    ArgInfo,
    LitKind,
    OvlCallScope,
    OvlOutcome,
    OvlResult,
    copy_args,
    cxx_lref_inout,
    has_opaque_ffi,
    is_collection_lit,
}
import Sema::Type::Stmt::TyperFrame
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::constraint_conjuncts
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}
import std

/// The operand of a `&e` written as a call argument, or null when `e` is
/// not that shape. Bare `&e` only: `(&e)` is address-of, as in C++. One
/// decoder, three readers (arg_info, finish_call_args, _call_through).
pub fn mode_marker_operand(e: *Expr?) -> *Expr? {
    if e == &null {
        return &null
    }

    if !isa<UnaryOperatorExpr>(e) {
        return &null
    }

    var *u = cast<UnaryOperatorExpr>(e)
    if u->op_token.kind != TokenKind::OpAmp || u->const_addr {
        return &null
    }

    return u->operand
}

/// `e` as written is `const &x`, which is never the `&` marker: it is a
/// `*const T` wherever it is passed. Null otherwise.
pub fn const_addr_arg(e: *Expr) -> *UnaryOperatorExpr? {
    var u: *UnaryOperatorExpr? = dyn_cast<UnaryOperatorExpr>(e)
    if u == &null || !u->const_addr {
        return &null
    }

    return u
}

/// The generic record instances a written type names, nested ones included
/// (`*Bare<U>`, `[Bare<U>]`, `Outer<Bare<U>>`), each by the node that names
/// it. A `typeof e` names no record: `e`'s own type was checked where it was
/// written.
pub class RecordTypeScan derives RecursiveASTVisitor<RecordTypeScan> {
    pub var found: [*Type]
    fn RecordTypeScan(self) { }

    fn visit_type(self, t: *Type) -> bool {
        if is_null_addr(t) || isa<TypeOfType>(t) {
            return true
        }

        if isa_and_present<RecordType>(canon_unqual(t->canonical)) {
            self.found.push(t)
        }

        return true
    }
}

// TODO(DUCK-GENERIC): T uses chain_info, check_convertible, conv, ded_scratch, denoted_type, dotted_variant_shape, fail, finish, flow, fn_return_type, lint_cast_into_slot, list_literal_shape, ... (25). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> CallTyping {
    @move
    fn CallTyping(self, other: Self) = default
    fn CallTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// _functor_call is resolving: the winner is the call's `functor_op`.
    priv var _functor_next: bool = false

    /// The type the call being typed is expected to have, until its own
    /// resolution (_call_candidates, _ctor_call) takes it, before any argument
    /// is typed: an argument's own call sets and clears it for itself.
    priv var _call_expect: *Type? = null

    /// The types the call `_alts_node` may be expected to have: its place
    /// takes one parameter type per candidate and the candidates disagree
    /// (_type_call_args). The call tries each and keeps the one it can be.
    priv var _alts:      [*Type]
    priv var _alts_node: *CallExpr? = null

    /// The types of `_alts` that call `_alt_hits_node` could be, when more
    /// than one (_single_hit), left for the call whose argument it is
    /// (_note_ambiguous).
    priv var _alt_hits:      [*Type]
    priv var _alt_hits_node: *CallExpr? = null

    /// # argument plumbing

    /// Type `e` now unless it is an untyped literal, and describe it.
    ///
    /// A named argument has no node of its own: `f(x: 1)` is parsed as an
    /// AssignOperatorExpr whose operator token is `:` and whose lhs is a bare
    /// identifier. `named_call_arg_value` is the one decoder of that shape
    /// (the RAV skips the label for the same reason). Unwrap it here so that
    /// everything downstream: literal shapes, conversion checks, the
    /// diagnostics, sees the VALUE, with the name carried beside it for
    /// OverloadResolution to place.
    fn arg_info(self, e_in: *Expr) -> ArgInfo {
        var a  = ArgInfo()
        var *e = e_in
        a.carrier = e_in
        var value: *Expr? = named_call_arg_value(e_in)
        if value != &null {
            var *na = cast<NamedArgExpr>(e_in)
            a.name       = self.dyn()->sc->ctx->get_spelling(na->name)
            a.name_range = na->name.range
            e            = value
        }

        a.expr  = e
        a.range = e->range

        // The `&` marker: record the operand's view BEFORE the whole `&e` is
        // typed. Both views exist until selection decides which one the
        // parameter reads; typing the operand first makes the outer typing a
        // memo hit on it.
        var _op: *Expr? = mode_marker_operand(e)
        if _op != &null {
            // `&x[i]` before the parameter is known: an `@inout` / `T&`
            // argument writes it, a pointer argument may. The place form of
            // a split subscript on a mutable container, else the read form,
            // whose const lvalue an `@inout` then refuses.
            self.dyn()->mark_subscript_use(_op, SUB_SOFT)
            self.dyn()->type_of(_op, &null)
            a.marked      = true
            a.inner_ty    = _op->type_
            a.inner_cat   = _op->value_category
            a.inner_const = const_lvalue(_op)
        }

        if self.dyn()->list_literal_shape(e, &a) {
            return a
        }

        if self.dyn()->literal_shape(e, &a) {
            return a
        }

        if self.dyn()->literal_expr_shape(e, &a) {
            return a
        }

        if self.dyn()->range_literal_shape(e, &a) {
            return a
        }

        if self.dyn()->dotted_variant_shape(e, &a) {
            return a
        }

        a.ty = self.dyn()->type_of(e, &null)
        // `take(P)`: a type is no argument, not an unknown one. Nor is a
        // method (`apply(Sq::area)`): left dependent, any parameter takes it
        // and codegen meets a call with no object. A generic function or an
        // overload set stays dependent: a candidate's `fn` parameter may
        // still pick its instance.
        if a.ty == &null && self.dyn()->names_method(e) {
            self.dyn()->reject_callable_value(e)
        } else if a.ty == &null {
            self.dyn()->reject_type_value(e)
        }

        if a.ty == &null && !e->is_poisoned() {
            a.dependent = true
        }

        if a.ty != &null {
            a.c_alias = c_alias_value(
                self.dyn()->sc->well_known,
                expr_written_type(e),
            )
        }

        a.cat      = e->value_category // set by the typer's finish (paren copies its inner).
        a.is_const = const_lvalue(e)
        // An atomic argument is the value one load gives. The marker's view
        // (`inner_ty`) keeps the place: `&n` names it.
        if canon_has_atomic(a.ty) {
            a.ty       = canon_unqual(a.ty)
            a.cat      = Expr::ValueCategory::RValue
            a.is_const = false
        }

        // Passing a MOVE value moves it: the type decides, not the
        // expression, and no std::move is needed. So a MOVE lvalue
        // binds as the xvalue C++ would need: `v.push_back(m)` takes
        // push_back(T&&), and MoveCheck counts the call as the move. A const
        // one cannot be moved from and stays an lvalue.
        if a.cat == Expr::ValueCategory::LValue
            && !a.is_const
            && moves_on_pass(self.dyn()->sc, a.ty) {
            a.cat        = Expr::ValueCategory::XValue
            a.pass_moves = true
        }

        // An `if` whose arms are all lvalues of its type is a C++
        // conditional of lvalues, itself an lvalue ([expr.cond]/5): it
        // binds `const T&`, not `T&&`, and the callee copies. To Kairo the
        // expression stays a value: only the binding reads this.
        var arms_const = false
        if a.cat == Expr::ValueCategory::RValue
            && if_of_lvalues(e, a.ty, &arms_const)
            && !moves_on_pass(self.dyn()->sc, a.ty) {
            a.cat       = Expr::ValueCategory::LValue
            a.is_const  = arms_const
            a.if_lvalue = true
        }

        return a
    }

    /// `const &x` given to an `@inout` parameter (`what` names it): the
    /// parameter writes the variable, and `const &x` is a pointer to const.
    /// The fix-it drops `const `, leaving the `&x` marker.
    priv fn _const_addr_to_inout(self, u: *UnaryOperatorExpr, what: string) {
        var inout = LangAttrs::quoted(LangAttrs::param_inout())
        var b = self.dyn()->sc->diag->report(
            DiagID::SC097E,
            u->range.start,
            f"'const &' cannot mark an argument to {inout} {what}: the parameter writes its argument, and 'const &' makes a pointer to const",
        )

        b.first(u->range)
        b.remove(
            SourceRange(u->range.start, u->op_token.range.start),
            "pass the variable marked '&' instead",
        )

        b.emit()
        u->poison()
    }

    fn build_args(self,
                  list:       FrozenList<*Expr>,
                  @inout out: [ArgInfo],
                  cands:      *[*Decl]? = &null) -> bool {
        var ok = true
        for var i: usize = 0; i < list.size(); ++i {
            var *e = list[i]
            if is_null_addr(e) {
                continue
            }

            // Moving an element out writes its container: the argument of a
            // hand-off is the place form of a split subscript on a mutable
            // container (as `&x[i]` is), else the read form.
            if cands != &null && i == 0 && self._hands_off(cands) {
                self.dyn()->mark_subscript_use(e, SUB_SOFT)
            }

            var a                = self.arg_info(e)
            var arg_expr: *Expr? = a.expr
            if unwrap!(arg_expr)->is_poisoned() {
                ok = false
            }

            out.push(a)
        }

        return ok
    }

    /// `apply(twice, 4)` with a generic function or an overload set as an
    /// argument: typed as the member the candidates' function pointer
    /// parameters at its position pick (ExprTyper::callable_for_targets),
    /// so the call ranks a value. One no parameter picks deduces nothing
    /// (ArgInfo::callable), or stays dependent when a candidate is
    /// imported: C++ judges that call, except a generic function no imported
    /// function pointer parameter deduces (underdeduced_at). Positional
    /// arguments only: a named one has no position until a candidate places
    /// it.
    priv fn _callable_args(self, cands: *[*Decl], @inout args: [ArgInfo], has_receiver: bool) {
        for var i: usize = 0; i < args.size(); ++i {
            if args[i].name.size() > 0 {
                return
            }

            var *e? = args[i].expr
            if !args[i].dependent || !self.dyn()->names_callable(e) {
                continue
            }

            var targets: [*Type]
            for var c: usize = 0; c < cands->size(); ++c {
                var *f? = dyn_cast<FunctionDecl>((*cands)[c])
                if f != &null {
                    var t: *Type? = self.dyn()->param_target(unwrap!(f), i, has_receiver)
                    if t != &null {
                        targets.push(unwrap!(t))
                    }
                }
            }

            if self.dyn()->callable_for_targets(e, &targets) != &null {
                args[i] = self.arg_info(unwrap!(args[i].carrier))
            } else if !self._any_imported(cands) {
                // Deduces nothing; the winner's parameter picks it.
                args[i].dependent = false
                args[i].callable  = true
            } else if self.dyn()->underdeduced_at(e, &targets) {
                self.dyn()->reject_callable_value(unwrap!(e))
            }
        }
    }

    priv fn _any_imported(self, cands: *[*Decl]) -> bool {
        for var c: usize = 0; c < cands->size(); ++c {
            if decl_is_imported((*cands)[c]) {
                return true
            }
        }

        return false
    }

    /// Some function in `cands` hands its one argument off: `std::move`
    /// (the builtin `move`) or the C++ hand-off (decl_is_cxx_handoff). Only
    /// a hand-off takes an element out of its container; a plain `x[i]` to
    /// any other `@move` parameter is read, as a by-value argument is, and
    /// the move check refuses moving from that read.
    priv fn _hands_off(self, cands: *[*Decl]) -> bool {
        for var k: usize = 0; k < cands->size(); ++k {
            // typed locals: unwrap! of an untyped local in this generic body
            // does not lower
            var f_or: *FunctionDecl? = dyn_cast<FunctionDecl>((*cands)[k])
            if f_or == &null {
                continue
            }

            var f: *FunctionDecl = unwrap!(f_or)
            if decl_is_cxx_handoff(f, self.dyn()->sc->ctx) || self.dyn()->tu.is_builtin_move(f) {
                return true
            }
        }

        return false
    }

    /// The `&x` node, now known to be the marker: it reads as its operand.
    /// `&x` was typed as address-of before selection (it had to be: against
    /// `x: *i32` that is what it means); now that the parameter is known to
    /// be `@inout`, the node is an lvalue of T, not a `*T`. This is the one
    /// place a memoized expression type is rewritten, and only after
    /// selection, which is the only point the answer exists.
    ///
    /// `pt` is the substituted parameter canonical, or null when still
    /// dependent; the binding is re-checked against it so a deduced
    /// `@inout x: T` is judged on the type it actually became.
    priv fn _commit_marker(self, a: *ArgInfo, pt: *Type?) {
        var _op: *Expr? = mode_marker_operand(a->expr)
        if _op == &null {
            return
        }

        var *u = cast<UnaryOperatorExpr>(unwrap!(a->expr))
        u->is_mode_marker = true
        u->type_          = _op->type_
        u->value_category = Expr::ValueCategory::LValue
        // The callee may write the operand; the marker was no pointer
        // (Compiler/Spec/Nullables.md#weakening).
        self.dyn()->flow.inout_arg(_op, a->expr)
        if _op->is_poisoned() {
            u->poison()
            return
        }

        if pt == &null || pt->is_dependent() {
            return
        }

        if _op->type_ == &null {
            return
        }

        var lref: *Type? = self.dyn()->sc->types->cxx_lref(pt)
        var r = self.dyn()->conv.implicit_arg(
            _op->type_,
            lref,
            _op->value_category,
            const_lvalue(_op),
        )

        // `&a` for `@inout x: [T;]`: the marker stands for a view of a's
        // storage, typed as the slice it binds; codegen builds it.
        if r == ImplicitRank::None
            && self.dyn()->conv.inout_slice_view(
                _op->type_,
                pt,
                _op->value_category,
                const_lvalue(_op),
            ) {
            u->type_ = canon_unqual(pt)
            return
        }

        if r == ImplicitRank::None {
            self.dyn()->fail(
                u,
                DiagID::SC097E,
                f"cannot pass '{self.dyn()->tu.str(_op->type_)}' to an {LangAttrs::quoted(LangAttrs::param_inout())} parameter of type '{self.dyn()->tu.str(pt)}'; an {LangAttrs::quoted(LangAttrs::param_inout())} argument must be a mutable lvalue",
            )
        }
    }

    /// Parameter `p` is a forwarding reference a string literal deduces as
    /// a C string at: `T&&` (or a pack's `T&&...`) unsubstituted, or `pt`
    /// already substituted to `const char*&&`. The CallTyping side of
    /// OverloadResolution::_forwards_cstr, which judged the call so.
    priv fn _forwards_cstr_slot(self, p: *ParamDecl?, pt: *Type?) -> bool {
        if p == &null || p->type_ == &null {
            return false
        }

        var *u? = canon_unqual(unwrap!(p->type_)->canonical)
        if u != &null && isa<PackExpansionType>(u) {
            u = canon_unqual(cast<PackExpansionType>(u)->pattern)
        }

        if u != &null && isa<CXXLValueRefType>(u) {
            var *lr = cast<CXXLValueRefType>(u)->referee
            return !is_null_addr(lr)
                && isa_and_present<GenericParamType>(canon_unqual(lr))
                && canon_quals(lr) == QUAL_CONST
        }

        if u != &null && isa<CXXRValueRefType>(u) {
            var *rr = cast<CXXRValueRefType>(u)->referee
            if !is_null_addr(rr)
                && isa_and_present<GenericParamType>(canon_unqual(rr))
                && canon_quals(rr) == 0 {
                return true
            }
        }

        var *s? = if (pt != &null) => (canon_unqual(pt)) else => &null
        if s != &null && isa<CXXRValueRefType>(s) {
            return self.dyn()->tu.is_c_string_param(
                canon_unqual(cast<CXXRValueRefType>(s)->referee),
            )
        }

        return false
    }

    /// A concrete argument where the parameter, substituted, is still a
    /// checked parameter of the body being typed (`h<A>(b)` with `b: i32`,
    /// `self.put(0)` in a generic class, `add(u, 2)` with T := U): no
    /// instance decides it, and it is refused as a return or an initializer
    /// would be (TypeUtil::concrete_into_param). `rpt` is the slot the
    /// receiver's own arguments bind (_receiver_slot): resolution deduces
    /// a dependent receiver's record parameters from the arguments, so
    /// `self.put(5)` in `class <T> Cell` reaches here with `pt` i32 and
    /// only `rpt` says T. A `T?` slot is judged as its `T`. So is an
    /// argument no instance of the receiver's slot takes, `other: Self` of a
    /// `Box<T>` given a `Box<i8>` (Conversion::never_converts). True after
    /// checking.
    priv fn _check_concrete_into_param(self, a: *ArgInfo, pt: *Type?, rpt: *Type?) -> bool {
        if a->marked || a->expr == &null || unwrap!(a->expr)->type_ == &null {
            return false
        }

        var *from? = unwrap!(a->expr)->type_
        var *to?   = pt
        if self.dyn()->tu.concrete_into_param(
            from,
            self.dyn()->tu.strip_nullable(to),
        ) == &null {
            if self.dyn()->tu.concrete_into_param(
                from,
                self.dyn()->tu.strip_nullable(rpt),
            ) == &null
                && !self.dyn()->never_converts(from, rpt) {
                return false
            }

            to = rpt
        }

        self.dyn()->check_convertible(a->expr, to)
        return true
    }

    /// `p`'s declared type read at the receiver's own arguments, or null
    /// with no bound receiver. With `keep_unbound` a parameter the receiver
    /// does not bind (`f`'s own, an interface's reached through a bound)
    /// stays as declared; without it the result is null, so a type
    /// returned then is one the receiver decided. `elem` is the argument's
    /// place in the run `p` takes, when `p` is a pack.
    priv fn _receiver_slot(self,
                           f:            *FunctionDecl,
                           r:            *OvlResult,
                           p:            *ParamDecl,
                           elem:         usize,
                           keep_unbound: bool) -> *Type? {
        if r->receiver == &null || !r->receiver_bound || p->type_ == &null {
            return &null
        }

        var rs = Substitution(self.dyn()->sc)
        rs.keep_unbound = keep_unbound
        rs.bind_from_record(canon_unqual(r->receiver))
        // A member of a generic extension (`extend <U> Bag<U>`) is typed
        // over the extension's parameters.
        rs.bind_extension_of(
            unsafe (f as *Decl),
            dyn_cast_if_present<RecordType>(canon_unqual(r->receiver)),
        )

        // The receiver's own pack: `elem` is its element there, or the pack
        // that covers it (`P<i32, E...>`), whose length no one knows yet.
        var els: [*Type]
        var *g?          = param_type_pack_param(p)
        if g != &null && rs.pack_elems(g->owner, g->param_index, &els) {
            for var i: usize = 0; i < els.size() && i <= elem; ++i {
                var *pat? = pack_pattern(els[i])
                if pat != &null {
                    return pat
                }
            }

            return if elem < els.size() => argument_value_type(els[elem]) else => &null
        }

        return rs.substitute(unwrap!(p->type_)->canonical)
    }

    /// `i` is in `xs`.
    priv fn _listed(self, xs: *[usize], i: usize) -> bool {
        for var k: usize = 0; k < xs->size(); ++k {
            if (*xs)[k] == i {
                return true
            }
        }

        return false
    }

    /// True when `fd`, a representative, is lang item `k`; false when `k`
    /// is unbound.
    priv fn _is_lang_fn(self, fd: *Decl?, k: WellKnownType) -> bool {
        var d: *Decl? = self.dyn()->sc->well_known->get(k)
        return d != &null && NameLookup::representative(d) == fd
    }

    /// `@assume(c)` and `__builtin_unreachable()` outside an unsafe context
    /// at -O1 and above: the assert that checks the promise at -O0 is gone
    /// there, so a false condition is undefined behavior the compiler no
    /// longer catches.
    priv fn _warn_unchecked_assumption(self, n: *CallExpr, f: *FunctionDecl?) {
        if f == &null || self.dyn()->sc->ctx->ci->codegen.opt_level < 1 || self.dyn()->in_unsafe() {
            return
        }

        var which = ""
        var ub    = ""
        if f->lowers_to_assume || f->canonical_decl()->lowers_to_assume {
            which = "'@assume'"
            ub    = "a false condition"
        } else if self._is_lang_fn(
            NameLookup::representative(unsafe (f as *Decl)),
            WellKnownType::Unreachable,
        ) {
            which = "'__builtin_unreachable'"
            ub    = "reaching it"
        }

        if which.is_empty() {
            return
        }

        self.dyn()->sc->diag->report(
            DiagID::SC362W,
            n->range.start,
            f"{which} is unchecked at this optimization level: {ub} is undefined behavior; wrap it in 'unsafe' to acknowledge",
        ).first(n->range)->emit()
    }

    /// Migration tolerance: an unmarked argument to `@inout` bound; say so
    /// once per argument, at the argument, in words that say it will stop
    /// binding. No fixit by design (spec: MIGRATION).
    priv fn _warn_unmarked(self, args: *[ArgInfo], r: *OvlResult) {
        for var k: usize = 0; k < r->inout_unmarked.size(); ++k {
            var i = r->inout_unmarked[k]
            if i >= args->size() {
                continue
            }

            var *a = &(*args)[(i)]
            var pn = "<parameter>"
            if k < r->inout_params.size() && !is_null_addr(r->inout_params[k]) {
                pn = self.dyn()->tu.param_name(r->inout_params[k])
            }

            var pd: *ParamDecl? = if (k < r->inout_params.size()) => (r->inout_params[k])
                                  else => null
            var unsafe *bare = self.dyn()->tu.strip_parens(a->expr)
            if bare != &null && isa_and_present<IfExpr>(bare) {
                self._if_to_lref(unwrap!(a->expr), pd, pn)
                continue
            }

            // An error but not a poison: the argument types fine, only the marker is
            // missing, so poisoning would cascade into the rest of the call.
            var ub = self.dyn()->sc->diag->report(
                DiagID::SC097E,
                unwrap!(a->expr)->range.start,
                f"argument to {LangAttrs::quoted(LangAttrs::param_inout())} parameter '{pn}' must be marked with '&'",
            )

            ub.first(unwrap!(a->expr)->range)
            ub.insert(unwrap!(a->expr)->range.start, "&", "mark the argument with '&'")
            ub.emit()
        }
    }

    /// An `if` expression given to a `T&` parameter that was read as
    /// `@inout`. C++ binds `T&` to the conditional of two lvalues, so the
    /// callee would write an arm, while to Kairo the expression is a value.
    /// No `&` fix-it: `&(if ...)` is the address of a temporary (SC069E).
    priv fn _if_to_lref(self, e: *Expr, p: *ParamDecl?, pn: string) {
        var cxx_ref = p != &null
            && p->type_ != &null
            && isa_and_present<CXXLValueRefType>(canon_unqual(unwrap!(p->type_)->canonical))
        var what = if (cxx_ref) => (f"the C++ 'T&' parameter '{pn}'")
                   else => f"the {LangAttrs::quoted(LangAttrs::param_inout())} parameter '{pn}'"
        var b = self.dyn()->sc->diag->report(
            DiagID::SC357E,
            e->range.start,
            f"an 'if' expression cannot be passed to {what}; bind it to a variable",
        )

        b.first(e->range)
        if p != &null {
            b.note(p->range.start, f"'{pn}' is declared here")->child_first(
                p->range,
            )
        }

        b.emit()
    }

    /// The integer literal `e` (`0`, `(0)`, `-1`) as the argument of a call
    /// with a type rival (OvlResult::type_rival) goes to the backend exactly
    /// typed (IntegerLiteralExpr::cxx_exact). A bare `0` is an int to C++,
    /// which ties `usize` and `bool` overloads for it, though Kairo admits
    /// no integer to a `bool`. An `i32` is an int already.
    /// shortcut: folded literal arithmetic (`1 + 2`) stays an int, not
    /// pinned; pin the folded value if one ever ties.
    priv fn _pin_int_literal(self, e: *Expr?) {
        var *x? = strip_parens(e)
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null && u->is_prefix() && u->op_token.kind == TokenKind::OpMinus {
            x = strip_parens(u->operand)
        }

        var *lit? = dyn_cast_if_present<IntegerLiteralExpr>(x)
        if lit == &null || lit->type_ == &null {
            return
        }

        if !self.dyn()->tu.is_integer(lit->type_)
            || self.dyn()->tu.kind_of(lit->type_) == BuiltinKind::I32 {
            return
        }

        lit->cxx_exact = true
    }

    /// The type parameter `p` of the selected `f` takes in the call `r`
    /// resolved: `Self` and the receiver's and the call's generic arguments
    /// substituted, as finish_call_args reads each argument's slot. Null
    /// when it is still dependent.
    fn param_slot_type(self, f: *FunctionDecl, r: *OvlResult, p: *ParamDecl?) -> *Type? {
        if p == &null || p->type_ == &null {
            return &null
        }

        var *pt? = self._self_first(f, r, unwrap!(p->type_)->canonical, true)
        if pt != &null && (pt->is_dependent() || pt->in_generic_owner()) {
            pt = r->ded.substitute(pt)
        }

        return r->ded.through_receiver(f, r->receiver, pt)
    }

    /// After selection: type the untyped literals against their parameters,
    /// commit `&` markers, and re-check every argument against the
    /// substituted parameter type.
    fn finish_call_args(self, f: *FunctionDecl, args: *[ArgInfo], r: *OvlResult) {
        self._misused_in_body(f, args, r, BodyUse::CopiesArray)
        self._misused_in_body(f, args, r, BodyUse::WritesConst)
        var params: [*ParamDecl]
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            params.push(p)
        }

        // The resolver's param indices exclude a bound receiver; rebuild that
        // view from `receiver_bound`: once self is skipped the first real param
        // IS index 0, so an argument maps to it and never to `self`. Matching
        // the operand to `self` would check `x as Wrap` through a converting
        // ctor against Wrap itself.
        var view: [*ParamDecl]
        for var i: usize = 0; i < params.size(); ++i {
            if i == 0 && params[0]->is_self && r->receiver_bound {
                continue
            }

            view.push(params[i])
        }

        var elem:  usize         = 0 // the next argument of the pack's run is element `elem`.
        var given: [*ParamDecl?]
        for var i: usize = 0; i < args->size(); ++i {
            var *a = &(*args)[i]
            var pi = if (i < r->arg_to_param.size()) => (r->arg_to_param[i]) else => ARG_PACK_TAIL
            var p:     *ParamDecl? = null
            var known: *Type?      = null
            var at                 = elem
            if pi == ARG_PACK_TAIL {
                if at < r->pack_elems.size() {
                    known = r->pack_elems[at]
                }

                elem += 1
            }

            if pi != ARG_PACK_TAIL {
                if pi < view.size() {
                    p = view[pi]
                }
            } else {
                // The pack tail. By is_pack, not position: a named-only
                // parameter may follow the pack, and the last one is then it.
                for var k: usize = 0; k < view.size(); ++k {
                    if view[k]->is_pack {
                        p = view[k]
                        break
                    }
                }
            }

            given.push(p)

            // C's `...` tail takes a literal as its static bytes, `const
            // char *` (printf("%s", "x")). Any other value it cannot carry
            // (a class with a destructor or a transfer of its own) is said
            // here, with the edit, before the backend rejects the call. A
            // `string` keeps its own edit: its bytes are two calls away and
            // no conversion of its own reaches them.
            if pi == ARG_C_VARARG && f->ffi_c_variadic {
                var sl: *StringLiteralExpr? = self.dyn()->tu.c_string_literal(
                    a->expr,
                )

                if sl != &null {
                    self.dyn()->tu.mark_c_string(sl)
                    continue
                }

                if a->ty != &null && self.dyn()->tu.is_string(a->ty) && !unwrap!(a->expr)->is_poisoned() {
                    var b = self.dyn()->sc->diag->report(
                        DiagID::SC245E,
                        a->range.start,
                        "a 'string' cannot pass through C's '...'; pass its bytes as a C string with '.c_str().c_ptr()'",
                    )

                    b.first(a->range)
                    b.insert(
                        a->range.end,
                        ".c_str().c_ptr()",
                        "pass the string's NUL-terminated bytes",
                    )

                    b.emit()
                    unwrap!(a->expr)->poison()
                    continue
                }

                if a->ty != &null
                    && !unwrap!(a->expr)->is_poisoned()
                    && self.dyn()->reject_c_vararg_value(unwrap!(a->expr), a->ty, a->range) {
                    unwrap!(a->expr)->poison()
                    continue
                }
            }

            if p == &null || p->type_ == &null {
                if a->lit != LitKind::None {
                    self.dyn()->type_of(a->expr, &null)
                }

                continue
            }

            var *pt? = self._self_first(f, r, unwrap!(p->type_)->canonical, true)
            // A parameter that deduces from the argument (`T`, `Args&&...`)
            // takes whatever type the cast gave it, so `f(x as u64)` is not
            // redundant against the u64 it deduced: without the cast T is u32.
            var slot_deduced = pt != &null && (pt->is_dependent() || pt->in_generic_owner())
            if known != &null { // a pack element the call wrote or the receiver decided.
                pt = known
            } else if slot_deduced {
                pt = r->ded.substitute(pt)
            }

            // `other: Self` is `other: T`. Resolution already judged the
            // argument this way; this is the same rule applied to the winner.
            pt = r->ded.through_receiver(f, r->receiver, pt)

            // `fn <T> f(a: T)` called with an array: T is `[i32; 2]`, and the
            // parameter takes it by value, which the declaration's own check
            // (StmtTyping, SC045E) could not see. C++ would decay it to a
            // pointer and the callee would write the caller's array.
            // A runtime array has no compile-time size, so no instance can
            // be made for it, whatever the parameter's mode.
            var rt_arg: *FixedArrayType? = if (slot_deduced) => (runtime_array_of(pt)) else => &null
            if rt_arg != &null {
                var pn = self.dyn()->tu.param_name(p)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC413E,
                    a->range.start,
                    "a runtime-sized array cannot be a generic argument: it has no compile-time size",
                )

                b.first(a->range)
                b.note(
                    DiagCode(DiagID::SC413N),
                    p->range.start,
                    f"'{pn}' takes its type from this argument; a slice, '[{self.dyn()->tu.str(rt_arg->element)};]', can take the array",
                )->child_first(p->range)

                b.emit()
                unwrap!(a->expr)->poison()
                continue
            }

            if self.dyn()->reject_array_arg(a->expr, pt)
                || self._rt_length_mismatch(args, r, &view, a, p) {
                unwrap!(a->expr)->poison()
                continue
            }

            if slot_deduced && self.dyn()->ovl.array_by_value(f, p, pt) {
                var pn = self.dyn()->tu.param_name(p)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC045E,
                    a->range.start,
                    f"parameter '{pn}' takes '{self.dyn()->tu.str(pt)}' by value here, and an array is not copyable; make it 'const', {LangAttrs::quoted(LangAttrs::param_inout())}, or pass a slice",
                )

                b.first(a->range)
                b.note(p->range.start, f"'{pn}' is declared here, by value")->child_first(
                    p->range,
                )

                b.emit()
                unwrap!(a->expr)->poison()
                continue
            }

            // A C++ callee takes this argument through one implicit
            // user-defined conversion (-fcxx-implicit-conv): C++ performs
            // it, so the argument is emitted as written: a string literal
            // as its bytes, the `const char[N]` C++ converts from.
            if self._listed(&r->user_convs, i) {
                var sl: *StringLiteralExpr? = self.dyn()->tu.c_string_literal(
                    a->expr,
                )

                if sl != &null {
                    self.dyn()->tu.mark_c_string(sl)
                }

                continue
            }

            // A C++ `T&` is `@inout x: T` (cxx_lref_inout), judged against T.
            var inout = p->mode == ParamMode::Inout
            if pi != ARG_PACK_TAIL
                && cxx_lref_inout(f, p, a->marked)
                && (a->marked || self._listed(&r->inout_unmarked, i)) {
                inout = true
                var *cu? = if (pt != &null) => (canon_unqual(pt)) else => &null
                if cu != &null && isa<CXXLValueRefType>(cu) {
                    pt = cast<CXXLValueRefType>(cu)->referee
                }
            }

            // `@inout` with the marker: the operand is the argument.
            if inout && a->marked && pi != ARG_PACK_TAIL {
                self._commit_marker(
                    a,
                    if (pt != &null) => (canon_unqual(pt)) else => &null,
                )

                continue
            }

            // Unmarked (an error, CallTyping::_warn_unmarked): written all the
            // same, and judged as the reference binding resolution made it:
            // the by-value checks below would add "cannot convert 'D' to 'B'"
            // for a derived object that binds a base `T&` fine.
            if inout && !a->marked {
                self.dyn()->flow.inout_arg(a->expr, &null)
                given[i] = null // the write is followed.
                continue
            }

            self.dyn()->flow.pass_pointer(a->expr, pt)
            // A literal at an imported template's `T&&` (`fmt::print(fmt,
            // T&&... args)`, toml++'s `value_or(T&&)`): resolution deduced T
            // as a C string (OverloadResolution::_forwards_cstr), so the
            // literal goes as its bytes. Typed as a Kairo string it would be
            // a builtin::string temporary, which clang then deduces instead
            // and no C++ template knows how to format or store.
            if f->is_imported() && (!a->marked) && self._forwards_cstr_slot(p, pt) {
                var sl: *StringLiteralExpr? = self.dyn()->tu.c_string_literal(
                    a->expr,
                )

                if sl != &null {
                    self.dyn()->tu.mark_c_string(sl)
                    continue
                }
            }

            if a->lit != LitKind::None {
                // `&null` at a parameter C++ deduces (`Args&&...`) is the
                // nullptr_t it deduced it as.
                var *et? = pt
                if a->lit == LitKind::NullPtr && (pt == &null || pt->is_dependent()) {
                    et = self.dyn()->tu.nullptr_t_type()
                }

                self.dyn()->push_null_target(unwrap!(a->expr), p->type_, p)
                self.dyn()->type_of(a->expr, et)
                self.dyn()->pop_null_target()
                // The backend picks among the overloads again, and for a
                // bare literal it picks as C++ does.
                if a->lit == LitKind::Int && r->type_rival && !f->is_imported() {
                    self._pin_int_literal(a->expr)
                }

                self._check_concrete_into_param(
                    a,
                    pt,
                    self._receiver_slot(f, r, p, at, false),
                )

                continue
            }

            // A literal at an imported function's C string parameter: the
            // resolver ranked it so (OverloadResolution::_c_string_literal_arg,
            // the same test); StringLowering passes its bytes.
            if f->is_imported()
                && pt != &null
                && !inout
                && !a->marked
                && self.dyn()->tu.is_c_string_param(pt) {
                var sl: *StringLiteralExpr? = self.dyn()->tu.c_string_literal(
                    a->expr,
                )

                if sl != &null {
                    sl->c_string = self.dyn()->tu.as_value(pt)
                    continue
                }
            }

            // Before the dependent test: on a dependent receiver `pt` may
            // be the concrete type resolution deduced, and only the
            // receiver's slot is the checked parameter.
            if self._check_concrete_into_param(
                a,
                pt,
                self._receiver_slot(f, r, p, at, false),
            ) {
                continue
            }

            // Either side dependent, only reachable through a dependent
            // constructor call, is the instance's question, as it is for
            // an initializer field. One case is decided here: a `T?`
            // handed to a parameter that is that `T` in every instance
            // (`b.put(x)` with `x: T?` and `put(v: T)`) is judged as an
            // initializer is: a place is read as its value when proven
            // non-null, and anything else is the error it is at a concrete
            // `T`.
            if pt != &null && pt->is_dependent() {
                if !a->marked && unwrap!(a->expr)->type_ != &null {
                    // A member's parameter is read at the receiver's own
                    // arguments: on a dependent receiver the record's
                    // parameters were deduced from the arguments, and
                    // `put(v: T)` given a `U?` reads back as `U?`.
                    var *want? = pt
                    var *w?    = self._receiver_slot(f, r, p, at, true)
                    if w != &null {
                        want = w
                    }

                    if self.dyn()->tu.nullable_inner(self.dyn()->tu.as_value(want)) == &null
                        && self.dyn()->drops_null(unwrap!(a->expr)->type_, want) {
                        self.dyn()->check_convertible(a->expr, want)
                    }

                    // The receiver, or the record a constructor builds, says
                    // what the slot is. Resolution did not ask it: it assumes
                    // a dependent record's constructor takes anything, and
                    // reads `put(v: V)` on a `Bag<T>` as a `U` given one.
                    var *own? = self._receiver_slot(f, r, p, at, false)
                    if self.dyn()->tu.op_checked_head(
                        self.dyn()->tu.strip_nullable(own),
                    ) != &null {
                        self.dyn()->check_convertible(a->expr, own)
                    }
                }

                continue
            }

            if a->dependent {
                continue
            }

            // A generic function or an overload set: the member this
            // parameter, at what the call deduced, picks; a parameter still
            // dependent leaves it to each instance, as a dependent argument.
            if a->callable {
                if pt != &null && !pt->is_dependent() {
                    self.dyn()->check_convertible(a->expr, pt)
                }

                continue
            }

            // `Base::m(obj)`: the object binds `self` as C++'s implicit
            // object does, by reference, so a Derived needs no value
            // conversion (OverloadResolution ranked it so). EmitIR writes
            // it as `obj.Base::m()`; nothing is copied or sliced.
            // The same for a transfer constructor's source called by name,
            // `Base::Base(self, other)` (OverloadResolution::_transfer_upcast).
            var by_ref = p->is_self
            if !by_ref
                && f->transfer != TransferKind::NotTransfer
                && !r->receiver_bound
                && pi == 1
                && f->is_method() {
                by_ref = true
            }

            if by_ref
                && pt != &null
                && unwrap!(a->expr)->type_ != &null
                && Substitution(self.dyn()->sc).derives_from(
                    self.dyn()->tu.as_value(unwrap!(a->expr)->type_),
                    canon_unqual(pt),
                ) {
                continue
            }

            if pt != &null {
                self.dyn()->lint_cast_into_slot(
                    unwrap!(a->expr),
                    pt,
                    r->overloaded || slot_deduced,
                )

                // The resolver admitted this argument by the boundary rung;
                // check_convertible asks the plain lattice and would refuse
                // the very widening that picked the winner.
                if f->is_imported()
                    && unwrap!(a->expr)->type_ != &null
                    && self.dyn()->conv.abi_widen(unwrap!(a->expr)->type_, pt) != ImplicitRank::None {
                    continue
                }

                // an array into a runtime-array parameter, as the resolver
                // ranked it; the callee checks the length
                if self.dyn()->conv.binds_runtime_param(unwrap!(a->expr)->type_, pt) {
                    continue
                }

                // Admitted the same way: a zero-sized value for a `void`
                // parameter (OverloadResolution).
                if p->mode != ParamMode::Inout && self.dyn()->tu.zst_to_void_arg(unwrap!(a->expr)->type_, pt) {
                    continue
                }

                self.dyn()->check_convertible(a->expr, pt)
            }
        }

        // The callee runs once every argument is read. A marked one is
        // reported where its marker is committed.
        for var i: usize = 0; i < args->size(); ++i {
            self.dyn()->flow.still_bound((*args)[i].expr)
        }

        for var i: usize = 0; i < args->size(); ++i {
            var *a = &(*args)[i]
            if !a->marked {
                self.dyn()->flow.passed(a->expr, f, given[i], a->range)
            }
        }

        // The `name: value` wrapper is syntax, not a value: give it the type
        // of what it wraps so the dump does not report a hole where the
        // source only wrote a parameter name.
        for var i: usize = 0; i < args->size(); ++i {
            var *a = &(*args)[i]
            if a->carrier == &null || a->carrier == a->expr {
                continue
            }

            if unwrap!(a->expr)->is_poisoned() {
                unwrap!(a->carrier)->poison()
            }

            unwrap!(a->carrier)->value_category = unwrap!(a->expr)->value_category // the wrapper IS its value.
            self.dyn()->finish(unwrap!(a->carrier), unwrap!(a->expr)->type_)
        }
    }

    /// A call that binds a type parameter of `f` to a type some use in
    /// `f`'s body cannot take: the body was typed once, over T, and only
    /// this instance fails. BodyUse::CopiesArray: a fixed array, which the
    /// body copies or returns by value, and an array is not copyable
    /// (SC083E, as for a concrete one). BodyUse::WritesConst: a const
    /// type, which the body writes (SC071E, as for a concrete const
    /// place). Said at the argument T is deduced from (else the first),
    /// naming the generic, the parameter and the bound type, with a note
    /// at the use.
    priv fn _misused_in_body(self,
                             f:    *FunctionDecl?,
                             args: *[ArgInfo],
                             r:    *OvlResult,
                             use:  BodyUse) {
        if f == &null || r->ded.bindings.size() == 0 || args->size() == 0 {
            return
        }

        if decl_is_imported(unsafe (f as *Decl)) {
            return
        }

        var views: [*Decl]
        var slice_d: *Decl? = NameLookup::representative(
            self.dyn()->sc->well_known->get(WellKnownType::Slice),
        )

        if slice_d != &null {
            views.push(slice_d)
        }

        var vec_d: *Decl? = NameLookup::representative(
            self.dyn()->sc->well_known->get(WellKnownType::Vector),
        )

        if vec_d != &null {
            views.push(vec_d)
        }

        var scan: GenericBodyUseScan = GenericBodyUseScan(
            r->ded.bindings,
            use,
            views,
        )

        // Only a call that binds some parameter to such a type is scanned.
        var any = false
        for var i: usize = 0; i < r->ded.bindings.size(); ++i {
            if scan.binds(&r->ded.bindings[i]) {
                any = true
                break
            }
        }

        if !any {
            return
        }

        var site:     *Expr? = null
        var what             = ""
        var by_return        = false
        if use == BodyUse::CopiesArray
            && f->return_type != &null
            && scan.bound_param(f->return_type) {
            what      = "it returns"
            by_return = true
        } else if f->body_kind == FnBodyKind::Block && f->body_block != &null {
            scan.dispatch_stmt(f->body_block)
            site = scan.site
            what = scan.what.copy()
        }

        if scan.bound == &null || what.size() == 0 {
            return
        }

        if site == &null && !by_return {
            return
        }

        // The argument T is deduced from: the first whose parameter is T,
        // else the first whose parameter names T (`*T`, `[T;]`).
        var at:   *Expr? = (*args)[0].expr
        var found        = false
        for var pass = 0; pass < 2 && !found; ++pass {
            for var i: usize = 0; i < args->size() && i < r->arg_to_param.size(); ++i {
                var pi = r->arg_to_param[i]
                if pi == ARG_PACK_TAIL || pi == ARG_C_VARARG {
                    continue
                }

                var k = pi
                if f->params.size() > 0
                    && !is_null_addr(f->params[0])
                    && f->params[0]->is_self
                    && r->receiver_bound {
                    k += 1
                }

                if k >= f->params.size()
                    || is_null_addr(f->params[k])
                    || f->params[k]->type_ == &null {
                    continue
                }

                var *pt? = f->params[k]->type_
                var hit  = false
                if pass == 0 {
                    var probe = GenericBodyUseScan(r->ded.bindings, use, views)
                    hit = probe.bound_param(pt) && probe.param == scan.param
                } else {
                    hit = mentions(pt, scan.param)
                }

                if hit {
                    at    = (*args)[i].expr
                    found = true
                    break
                }
            }
        }

        if at == &null || at->is_poisoned() {
            return
        }

        var fname = self.dyn()->sc->ctx->get_spelling(f->name)
        var gp_param: *GenericParamType = unwrap!(scan.param)
        var tname = if (gp_param->param_name != &null) => (self.dyn()->sc->ctx->get_spelling(
                        unwrap!(gp_param->param_name)->name,
                    ))
                    else => "T"
        var bound = self.dyn()->tu.str(scan.bound)
        var code  = DiagID::SC071E
        var msg = f"'{fname}' writes a '{tname}', which is '{bound}' here, and a const value cannot be written; pass a mutable argument"
        if use == BodyUse::CopiesArray {
            code = DiagID::SC083E
            msg = f"'{fname}' copies a '{tname}', which is '{bound}' here, and an array is not copyable; pass a slice, or a pointer to the array"
        }

        var b = self.dyn()->sc->diag->report(code, at->range.start, msg)
        b.first(at->range)
        if site != &null {
            b.note(site->range.start, f"{what} a '{tname}'")->child_first(
                site->range,
            )
        } else if f->return_type != &null {
            b.note(
                unwrap!(f->return_type)->range.start,
                f"'{fname}' returns its '{tname}' by value",
            )->child_first(unwrap!(f->return_type)->range)
        }

        b.emit()
        at->poison()
    }

    /// A direct call whose argument length and runtime-array parameter
    /// extent are both constants and differ: the callee's entry check would
    /// stop the program on every run, so it is a compile error. The extent
    /// is a constant, or names one parameter whose argument is one.
    /// shortcut: an extent over a parameter (`n * 2`) is left to the entry
    /// check; substitute the arguments into ConstEval to cover it.
    priv fn _rt_length_mismatch(self,
                                args: *[ArgInfo],
                                r:    *OvlResult,
                                view: *[*ParamDecl],
                                a:    *ArgInfo,
                                p:    *ParamDecl) -> bool {
        var *pa? = dyn_cast_if_present<FixedArrayType>(p->type_)
        if pa == &null || !pa->runtime_extent || pa->size_expr == &null || a->ty == &null {
            return false
        }

        var *have? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(peel_ref(a->ty)),
        )

        if have == &null || !have->has_number() {
            return false
        }

        var *ext  = unwrap!(pa->size_expr)
        var *src? = ext
        var *id?  = dyn_cast_if_present<NamedIdentExpr>(strip_parens(ext))
        var *np? = if (id != &null) => (dyn_cast_if_present<ParamDecl>(
                       id->resolved_decl,
                   ))
                   else => &null
        if np != &null {
            src = &null
            for var j: usize = 0; j < args->size() && j < r->arg_to_param.size(); ++j {
                var pj = r->arg_to_param[j]
                if pj < view->size() && (*view)[pj] == np {
                    src = (*args)[j].expr
                }
            }
        }

        if src == &null {
            return false
        }

        var ce = ConstEval(self.dyn()->sc)
        var c  = ce.eval_int(src)
        if !c.ok || c.neg || c.overflow || c.mag == have->size_bits {
            return false
        }

        var *sm = self.dyn()->sc->ctx->sm
        var pn  = self.dyn()->tu.param_name(p)
        var et  = sm->get_text(ext->range)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC417E,
            a->range.start,
            f"'{sm->get_text(a->range)}' has {have->size_bits} elements, but '{pn}' needs {et} = {c.mag}",
        )

        b.first(a->range)
        b.note(
            DiagCode(DiagID::SC417N),
            p->range.start,
            f"'{pn}' is declared here, with length '{et}'",
        )->child_first(p->range)

        b.emit()
        return true
    }

    /// `t` with an interface member's `Self` read as the receiver, BEFORE
    /// the deduction substitutes: a generic interface's Self is `I<T>` over
    /// its own parameters, and once `Container<i32>::get` binds T it reads
    /// `I<i32>`, which the Self rule no longer recognizes. A dependent
    /// receiver (a bound's T) goes first only for a parameter `(any)`: a
    /// parameter left dependent is the instance's to check either way, while
    /// a return type has to substitute, and call_result_type says why that
    /// fails once Self is the caller's T.
    priv fn _self_first(self, f: *FunctionDecl, r: *OvlResult, t: *Type?, any: bool) -> *Type? {
        if t == &null || r->receiver == &null {
            return t
        }

        if unwrap!(r->receiver)->is_dependent() && !any {
            return t
        }

        return r->ded.through_receiver(f, r->receiver, t)
    }

    /// The declared return type of `f` after deduction. Expression-bodied
    /// functions without an annotation are inferred on demand.
    fn call_result_type(self, f: *FunctionDecl, r: *OvlResult) -> *Type? {
        if f->is_noreturn {
            return self.dyn()->tu.builtin(BuiltinKind::Never)
        }

        // A generator's handle is formed before the substitution below, so a
        // set that names the callee's parameters is read at the call with
        // the rest of the result.
        var rt: *Type? = self._self_first(
            f,
            r,
            panic_gen_handle(&self.dyn()->tu, f, self.dyn()->fn_return_type(f)),
            false,
        )

        if rt == &null {
            return &null
        }

        // A GENERIC interface's `-> Self` through a bound `C`: Self is
        // `I<T>`, dependent, so substituting first does not leave it alone
        // as it does a non-generic `record(I)`: with the qualifier binding
        // T, it would read `I<i32>`. Read Self as C first, and let C stand
        // for itself in the substitution that follows, which the rest of
        // the type (`-> (Self, U)`) still needs. C is any dependent head: a
        // bounded parameter, or an associated type (`T::Item::make()` and
        // `x.clone()` on `x: T::Item` are `T::Item`), whose own parameters
        // this call's deduction never binds either.
        if rt->is_dependent() && r->receiver != &null && unwrap!(r->receiver)->is_dependent() {
            var rc:  *Type? = canon_unqual(r->receiver)
            var *rs?        = r->ded.through_receiver(f, r->receiver, rt)
            if (isa_and_present<GenericParamType>(rc) || isa_and_present<AssocType>(rc))
                && rs != rt {
                r->ded.bind_identity(rc)
                rt = rs
            }
        }

        // A member type of the receiver's generic class (`-> Self::P` on
        // `L<i32>`) is no parameter but still reads through the receiver:
        // `L<i32>::P` (InGenericOwner).
        if unwrap!(rt)->is_dependent() || unwrap!(rt)->in_generic_owner() {
            var *s? = r->ded.substitute(rt)
            if s == &null && r->cxx_ret != &null {
                s = r->cxx_ret
            }

            if s == &null { // still dependent: caller marks unknown.
                return &null
            }

            rt = s
        }

        // An imported template whose declared return type IS its SFINAE
        // (`enable_if_t<cond, int>`, `-> decltype(...)`) imports opaque;
        // clang's specialization has the real one (_clang_substitute); so
        // does an instance argument that imports opaque (`make_pair`).
        if r->cxx_ret != &null && has_opaque_ffi(rt, true) {
            rt = r->cxx_ret
        }

        // The same opaque with a dereference of a pointer to the enclosing
        // generic's parameter as argument (`cxx::std::move(*slot)` on `slot:
        // *T`, Compiler/Memory/ArenaList.k): clang was never asked
        // (_clang_substitute), and the declared spelling names the CALLEE's
        // template parameters (`__libcpp_remove_reference_t<_Tp>&&`), which
        // mean nothing at the call. Deferring on the untyped argument keeps
        // the declared spelling from being substituted (the
        // local is `auto`, no cast spells `_Tp`). Only for the dereference:
        // `move(a0)` on `a0: A0` has always carried the opaque, and an
        // enclosing Kairo call (ASTContext's `_with_cleanup(&list, ...)`)
        // relies on it staying typed.
        if r->cxx_ret == &null && r->deref_dep && f->is_imported() && has_opaque_ffi(rt) {
            return &null
        }

        // A non-template C++ function declared `auto` (`auto* as_array()`
        // on toml++'s node_view<node>) imports its placeholder, an opaque
        // nothing can use: clang deduces it here, at the first call.
        // `rt` is the Kairo-side imported type, never clang's: reading it
        // needs no set lock; deduced_return reads clang's under it.
        if r->cxx_ret == &null
            && f->is_imported()
            && has_opaque_ffi(rt)
            && self.dyn()->sc->foreign != &null {
            var fsc: *SemaContext        = self.dyn()->sc
            var fi:  *ForeignInstantiate = unwrap!(fsc->foreign)
            var *dr?                     = fi->deduced_return(f)
            if dr != &null {
                rt = dr
            }
        }

        // An interface member's `Self` is the receiver, so `-> Self` through a
        // bound `T impl I` reads back as T. AFTER the deduced substitution,
        // not before, and the order is not cosmetic: rewriting first turns
        // `-> Self` into `T`, and `T` is the CALLER's parameter, which this
        // call's deduction never binds: substitute would fail and the call
        // would type as unknown. Substituting first leaves `record(I)` alone
        // (a non-generic interface's record is not dependent) and the rewrite
        // then lands on the finished type.
        rt = r->ded.through_receiver(f, r->receiver, rt)
        // Register the generic function instance for M1/EmitPlan (see spec).
        // An extension member's instance arguments are its extension's, then
        // its own: the order Speller::template_params spells them in.
        var *ext? = decl_extension_of(unsafe (f as *Decl))
        var ext_n = if (ext != &null) => (decl_generic_params(
                        unsafe (ext as *Decl),
                    ).size())
                    else => (0)
        if f->generic_params.size() > 0 || ext_n > 0 {
            var args: [*Type]
            var ok = (ext == &null || r->ded.bound_args(ext, &args))
                && r->ded.bound_args(unsafe (f as *Decl), &args)
            if ok {
                r->instance = self.dyn()->sc->instances->instance_for(
                    NameLookup::representative(unsafe (f as *Decl)),
                    &args,
                    self.dyn()->sc->ctx->fid,
                    NameLookup::ctx_of(unsafe (f as *Decl)),
                )
            } else {
                // Dependent: keep what deduction found, for the enclosing
                // generic's instances to substitute (CallExpr::dep_args).
                r->dep_args.clear()
                var dok = (ext == &null || self._loose_args(r, ext, &r->dep_args))
                    && self._loose_args(r, unsafe (f as *Decl), &r->dep_args)

                if !dok {
                    r->dep_args.clear()
                }
            }
        }

        return panic_yield_canonical(&self.dyn()->tu, rt)
    }

    /// `owner`'s deduced arguments, dependent ones included; false only on
    /// an unbound parameter or a pack.
    priv fn _loose_args(self, r: *OvlResult, owner: *Decl, @inout out: [*Type]) -> bool {
        var gps = decl_generic_params(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack {
                return false
            }

            var *b? = r->ded.lookup(owner, gp->index)
            if b == &null {
                return false
            }

            out.push(b)
        }

        return true
    }

    /// `f`'s `impl` bounds, read off its own clause (its representative's
    /// when it has none). The bound table holds only this module's
    /// declarations, so an imported callee's bounds (a library function's,
    /// a library type's constructor's) are read from the clause itself.
    priv fn _impl_bounds_of(self, f: *FunctionDecl?) -> [*ConstraintExpr] {
        var out: [*ConstraintExpr]
        if f == &null {
            return out
        }

        var req: *Expr? = f->requires_clause
        if req == &null {
            req = decl_requires_clause(
                NameLookup::representative(unsafe (f as *Decl)),
            )
        }

        var cs: [*ConstraintExpr]
        constraint_conjuncts(req, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            if !cs[i]->is_derives() {
                out.push(cs[i])
            }
        }

        return out
    }

    /// `f`'s `impl` bounds where the call binds one of its parameters to a
    /// bounds-checked parameter of the CALLER (`one(x)` with `x: T` inside
    /// `fn <T> fwd`), a forwarded pack's elements included (`print_all(
    /// args...)`). The caller's body is checked once, against its own bounds
    /// (generics.mdx), so the bound must be one of them: left to the
    /// instance, `fwd` compiled whatever it was given, and a non-conforming
    /// argument failed in C++ or not at all. A concrete argument is
    /// ConformanceChecking's, at the instance; a `: type` caller is C++'s.
    /// False on the first bound the caller's parameter does not grant,
    /// reported at `n` unless `n` is null (a conversion's constructor rung
    /// reports the conversion's own bound error instead).
    ///
    /// A member's clause on its record's parameters (`fn get(self) requires
    /// T impl Loud` in `class <T> Box`) is held the same way: `b->get()`
    /// with `b: *Box<U>` needs U's bounds to grant Loud. The receiver binds
    /// T := U (Deduction::bind_from_record) before this runs.
    ///
    /// The bounds of the extension declaring `f` come first
    /// (check_extension_bounds): `a == b` or `a.same(b)` with `a: Box<U>`
    /// and the member in `extend <T impl Eq> Box<T>` needs U's bounds to
    /// grant Eq too. Every member form calls this: a call, an operator, a
    /// subscript, an `op as` cast.
    fn check_forwarded_bounds(self, n: *Expr?, f: *FunctionDecl?, r: *OvlResult) -> bool {
        if f == &null {
            return true
        }

        if !self.check_extension_bounds(n, f, &r->ded) {
            return false
        }

        var *fd         = unsafe (f as *Decl)
        var req: *Expr? = f->requires_clause
        if req == &null {
            req = decl_requires_clause(NameLookup::representative(fd))
        }

        if f->generic_params.size() == 0 && (req == &null || !f->is_method()) {
            return true
        }

        var at = if (n != &null) => (unwrap!(n)->range) else => SourceRange::invalid()
        return self._forwarded_clause_ok(at, n != &null, fd, req, &r->ded)
    }

    /// The bounds of the generic record `rec` a generic body constructs
    /// (`Box<U>(u)`, `Box<U>{ .. }`, `@create Box<U>(u)` inside `fn <U>`),
    /// held to the caller's bounds as a generic callee's are
    /// (check_forwarded_bounds): an argument that is a bounds-checked
    /// parameter of the caller needs its bounds to grant the record's. A
    /// concrete argument is ConformanceChecking's, at the instance. False on
    /// the first bound not granted, reported at `at`. A type that names the
    /// record is an instance of it too (check_type_bounds).
    fn check_record_bounds(self, at: SourceRange, rec: *Type?) -> bool {
        if rec == &null || !rec->is_dependent() {
            return true
        }

        var unsafe *d = self.dyn()->tu.record_decl(rec)
        if d == &null {
            return true
        }

        var pat: *Decl? = NameLookup::representative(
            self.dyn()->tu.pattern_of(d),
        )

        if pat == &null || self.dyn()->tu.generic_params_of(pat).size() == 0 {
            return true
        }

        var ded = Deduction(self.dyn()->sc, &null)
        ded.bind_own(rec)
        return self._forwarded_clause_ok(
            at,
            true,
            unwrap!(pat),
            decl_requires_clause(pat),
            &ded,
        )
    }

    /// check_record_bounds for each generic record the written type `t`
    /// names (`var b: Bare<U>`, a parameter, result or field type, `*Bare<U>`
    /// and the other nested forms): a type is an instance of the record
    /// wherever it is named, and a generic body is checked once, against its
    /// own bounds (generics.mdx). Each is reported where it is written.
    fn check_type_bounds(self, t: *Type?) {
        if t == &null || unwrap!(t)->is_poisoned() {
            return
        }

        var scan = RecordTypeScan()
        scan.dispatch_type(t)
        for var i: usize = 0; i < scan.found.size(); ++i {
            var *x = scan.found[i]
            if x->range.is_valid() {
                self.check_record_bounds(x->range, canon_unqual(x->canonical))
            }
        }
    }

    /// A dependent call's deduced arguments (OvlResult::dep_args, filled by
    /// call_result_type), frozen for its node, for EmitIR to spell: the
    /// call has no instance, and the backend must not deduce what Sema
    /// bound. Empty when `r` has an instance or nothing was deduced. A
    /// return, not an @inout: OperatorTyping reaches this through dyn(),
    /// which the backend binds, and an @inout argument there is an address.
    fn frozen_dep_args(self, r: *OvlResult) -> FrozenList<*Type> {
        if r->instance != &null {
            return create_empty_frozen_list<*Type>()
        }

        var reg: *InstantiationRegistry? = self.dyn()->sc->instances
        if reg != &null {
            reg->note_void_args(r->decl, r->dep_args)
        }

        return self._frozen_types(r->dep_args)
    }

    /// `xs` copied into the context's arena, for a node to keep.
    priv fn _frozen_types(self, const xs: [*Type]) -> FrozenList<*Type> {
        var out = create_empty_frozen_list<*Type>()
        var n   = xs.size()
        if n == 0 {
            return out
        }

        var arr = self.dyn()->sc->ctx->alloc_array<*Type>(n)
        for var i: usize = 0; i < n; ++i {
            arr[i] = xs[i]
        }

        out.from_raw(arr, n)
        return out
    }

    /// The bounds of the extension declaring `f`, a member found on a
    /// dependent receiver (`[T;]`'s `op ==` from `extend <T impl Eq>
    /// Slice<T>`), held to the caller's bounds as a generic callee's are
    /// (check_forwarded_bounds). `ded` binds the extension's parameters
    /// from the receiver (Deduction::bind_from_extension). True when `f` is
    /// no extension's member; false on the first bound not granted,
    /// reported at `at` unless it is null, naming `f`.
    fn check_extension_bounds(self, at: *Expr?, f: *FunctionDecl?, ded: *Deduction) -> bool {
        var *ext? = decl_extension_of(f)
        if ext == &null {
            return true
        }

        var ed:      *Decl  = ext
        var subject: *Decl? = f
        return self._forwarded_clause_ok(
            if (at != &null) => (unwrap!(at)->range) else => SourceRange::invalid(),
            at != &null,
            ed,
            decl_requires_clause(ed),
            ded,
            subject,
        )
    }

    /// The shared rule of check_forwarded_bounds and check_record_bounds:
    /// each `impl` or `derives` conjunct of `owner`'s clause `req` whose
    /// parameter `ded` binds to a bounds-checked parameter of the caller
    /// (keyed by `owner`), then any other conjunct ConformanceChecking finds
    /// no bound grants (a disjunction of conformances). Reported at `at`
    /// when `report`, naming `subject` when given (an extension's member:
    /// the extension itself has no name to show), else `owner`.
    priv fn _forwarded_clause_ok(self,
                                 at:      SourceRange,
                                 report:  bool,
                                 owner:   *Decl,
                                 req:     *Expr?,
                                 ded:     *Deduction,
                                 subject: *Decl? = null) -> bool {
        if req == &null {
            return true
        }

        var *named = if (subject != &null) => (unwrap!(subject)) else => owner

        var cs: [*ConstraintExpr]
        constraint_conjuncts(req, &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *k                   = cs[i]
            var id: *NamedIdentExpr? = dyn_cast<NamedIdentExpr>(k->lhs)
            if id == &null || is_null_addr(k->rhs) || k->rhs->canonical == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<GenericParamDecl>(id->resolved_decl)
            if gp == &null {
                continue
            }

            var key: *Decl?  = self._clause_param_key(ded, owner, unwrap!(gp))
            var xs:  [*Type]
            if gp->is_pack {
                if !ded->pack_elems(key, gp->index, &xs) {
                    continue
                }
            } else {
                var *b? = ded->lookup(key, gp->index)
                if b != &null {
                    xs.push(b)
                }
            }

            var iface: *Type? = canon_unqual(k->rhs->canonical)
            if unwrap!(iface)->is_dependent() {
                var *s? = ded->substitute(iface)
                if s != &null {
                    iface = canon_unqual(s)
                }
            }

            for var j: usize = 0; j < xs.size(); ++j {
                var x: *Type? = canon_unqual(xs[j])
                if x != &null && isa<PackExpansionType>(x) {
                    x = canon_unqual(cast<PackExpansionType>(x)->pattern)
                }

                if x != &null && isa<VariadicPackType>(x) {
                    x = canon_unqual((cast<VariadicPackType>(x)->param))
                }

                var cgp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(x)
                if cgp == &null {
                    continue
                }

                if self._param_meets(x, iface, k->is_derives()) {
                    continue
                }

                if report {
                    var none = llvm::SmallVector<*ConstraintExpr, 8>()
                    self._report_forwarded(
                        at,
                        named,
                        k,
                        unwrap!(cgp),
                        unwrap!(x),
                        unwrap!(iface),
                        Slice<const *ConstraintExpr>(
                            none.data(),
                            none.size(),
                        ),
                        true,
                    )
                }

                return false
            }
        }

        var open: *GenericParamType? = null
        var part: *Expr? = ConformanceChecking(self.dyn()->sc).ungranted_conjunct(
            unwrap!(req),
            ded,
            &open,
        )

        if part == &null {
            return true
        }

        var ot:  *Type?             = open
        var cgp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(ot)
        if cgp == &null {
            return true
        }

        if report {
            self._report_ungranted(at, named, unwrap!(part), unwrap!(cgp), ot)
        }

        return false
    }

    /// The declaration `ded` binds `gp`, a parameter named in a clause of
    /// `owner`, under: `gp`'s own owner or its representative (a record's
    /// or an extension's for a member's clause on `T`), else `owner` when
    /// it is the same declaration. `owner` alone is the wrong key for a
    /// member's clause: the member's own parameter at T's index would
    /// stand in for T.
    priv fn _clause_param_key(self,
                              ded:   *Deduction,
                              owner: *Decl,
                              gp:    *GenericParamDecl) -> *Decl? {
        var gpo: *Decl? = gp->owner
        if gpo == &null {
            return owner
        }

        var rep: *Decl? = NameLookup::representative(gpo)
        if self._binds_param(ded, gpo, gp) {
            return gpo
        }

        if self._binds_param(ded, rep, gp) {
            return rep
        }

        if rep == NameLookup::representative(owner) {
            return owner
        }

        return gpo
    }

    /// `ded` has a binding for `gp` under `key`.
    priv fn _binds_param(self, ded: *Deduction, key: *Decl?, gp: *GenericParamDecl) -> bool {
        if key == &null {
            return false
        }

        if gp->is_pack {
            var xs: [*Type]
            return ded->pack_elems(key, gp->index, &xs)
        }

        return ded->lookup(key, gp->index) != &null
    }

    /// The attribute an allocation attribute's minted callee was written as
    /// (`alloc` for the create_slice `@alloc(count: n) T` calls): its token
    /// is the attribute's, its name alloc.k's. "" for a name the program
    /// wrote.
    priv fn _alloc_attr_word(self, id: *NamedIdentExpr) -> string {
        var written = self.dyn()->sc->ctx->get_spelling(id->name.range)
        var cname   = self.dyn()->sc->ctx->get_spelling(id->name)
        if written.size() > 0 && written != cname && LangAttrs::is_alloc_attr(written) {
            return written
        }

        return ""
    }

    /// `create<T>(args)`, `create_in<T, A>(args)`, `try_create<T>(args)`,
    /// `try_create_in<T, A>(args)`, `create_slice<T>(n)`,
    /// `create_slice_in<T, A>(n)`: what the 0.3.0 compiler lowers the
    /// allocation attributes to, which alloc.k keeps for it. A program
    /// writes the attribute: a call by name, through an alias too, is an
    /// error whose fix-it is the attribute form. `@alloc(count: n) T` still
    /// calls create_slice; its callee carries the attribute's token.
    priv fn _reject_retired_alloc_fn(self, n: *CallExpr, f: *FunctionDecl?) -> bool {
        if f == &null || self.dyn()->sc->well_known == &null {
            return true
        }

        var k = self.dyn()->sc->well_known->retired_alloc_fn_of(
            NameLookup::representative(unsafe (f as *Decl)),
        )

        if k == AllocFn::COUNT {
            return true
        }

        var slice = k == AllocFn::CreateSlice || k == AllocFn::CreateSliceIn
        var named = k == AllocFn::CreateIn
            || k == AllocFn::TryCreateIn
            || k == AllocFn::CreateSliceIn

        // The callee as written, and for the fix-it its type arguments: T,
        // then A.
        var at               = n->range
        var t                = ""
        var a                = ""
        var want:      usize = if (named) => (2) else => 1
        var have_types       = false
        var id_or: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
            self.dyn()->tu.strip_parens(n->callee),
        )

        if id_or != &null {
            var id: *NamedIdentExpr = unwrap!(id_or)
            if self._alloc_attr_word(id) != "" {
                return true
            }

            at = id->range
            if id->generic_args.size() == want {
                have_types = true
                t = self.dyn()->sc->ctx->get_spelling(
                    id->generic_args.get(0)->ty->range,
                )

                if named {
                    a = self.dyn()->sc->ctx->get_spelling(
                        id->generic_args.get(1)->ty->range,
                    )
                }
            }
        }

        var attr = LangAttrs::at(LangAttrs::create())
        if k == AllocFn::TryCreate || k == AllocFn::TryCreateIn {
            attr = LangAttrs::at(LangAttrs::try_create())
        }

        if slice {
            attr = LangAttrs::at(LangAttrs::alloc())
        }

        var shape = attr.copy()
        if slice {
            shape += if (named) => ("(count: n, in: A) T") else => "(count: n) T"
        } else {
            shape += if (named) => ("(in: A) T(args)") else => " T(args)"
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC381E,
            at.start,
            f"'{alloc_fn_name(k)}' is not called by name; write '{shape}'",
        )

        b.first(at)
        if have_types {
            var args = ""
            if n->args.size() > 0 {
                args = self.dyn()->sc->ctx->get_spelling(
                    n->args[0]->range | n->args[n->args.size() - 1]->range,
                )
            }

            var text = attr.copy()
            if slice {
                text += "(count: " + args
                if named {
                    text += ", in: " + a
                }

                text += ") " + t
            } else {
                if named {
                    text += "(in: " + a + ")"
                }

                text += " " + t + "(" + args + ")"
            }

            b.fix(n->range, text.copy(), f"write '{text}'")
        }

        b.emit()
        return false
    }

    /// `print_all(args...)`: a pack forwarded whole has no type of its own
    /// (ExprTyper leaves the expansion unknown), so the call resolves as
    /// Dependent and check_forwarded_bounds never sees it. The expansion
    /// fills a candidate's type pack, and each `impl` bound of that pack
    /// must be one of the forwarded pack's own, as for a single `T`. Which
    /// overload of a set the expansion selects is the instance's, so a set
    /// is an error only when every candidate has such a bound unmet: one
    /// that may take the expansion (no pack, no bound on it, a bound met,
    /// a C++ or non-generic function) leaves the call to the instance.
    priv fn _check_forwarded_pack(self, n: *CallExpr, all: [const *Decl;], const args: [ArgInfo]) {
        if all.size() == 0 {
            return
        }

        var x: *Type? = null
        for var i: usize = 0; i < args.size(); ++i {
            var pe: *PackExpansionExpr? = dyn_cast_if_present<PackExpansionExpr>(
                self.dyn()->tu.strip_parens((args)[i].expr),
            )

            if pe == &null {
                continue
            }

            var id: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
                self.dyn()->tu.strip_parens(pe->operand),
            )

            if id == &null {
                continue
            }

            var *pd? = dyn_cast_if_present<ParamDecl>(id->resolved_decl)
            if pd == &null {
                continue
            }

            var *cp? = param_type_pack_param(pd)
            if cp != &null {
                x = cp
                break
            }
        }

        if x == &null {
            return
        }

        var cgp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(x)
        if cgp == &null {
            return
        }

        // A forward declaration and its definition are one candidate.
        var seen  = llvm::SmallVector<*Decl, 2>()
        var fs    = llvm::SmallVector<*FunctionDecl, 2>()
        var unmet = llvm::SmallVector<*ConstraintExpr, 2>()
        for var i: usize = 0; i < all.size(); ++i {
            var *rep? = NameLookup::representative((all)[i])
            var dup   = false
            for var j: usize = 0; j < seen.size(); ++j {
                if seen[j] == rep {
                    dup = true
                }
            }

            if dup {
                continue
            }

            seen.push_back(unwrap!(rep))
            var *f?                  = dyn_cast<FunctionDecl>((all)[i])
            var k:  *ConstraintExpr? = self._unmet_pack_bound(f, x)
            if k == &null {
                return
            }

            fs.push_back(unwrap!(f))
            unmet.push_back(unwrap!(k))
        }

        if fs.size() == 0 {
            return
        }

        var iface: *Type? = canon_unqual(unmet[0]->rhs->canonical)
        var more          = llvm::SmallVector<*ConstraintExpr, 8>()
        var same          = true
        for var i: usize = 1; i < unmet.size(); ++i {
            more.push_back(unmet[i])
            if canon_unqual(unmet[i]->rhs->canonical) != iface {
                same = false
            }
        }

        self._report_forwarded(
            n->range,
            unsafe (fs[0] as *Decl),
            unmet[0],
            unwrap!(cgp),
            unwrap!(x),
            unwrap!(iface),
            Slice<const *ConstraintExpr>(more.data(), more.size()),
            same,
        )
    }

    /// The type of the parameter argument `i` reaches at every candidate of a
    /// call only the instance resolves, or null when the candidates differ or
    /// where it lands is the instance's to say. A pack expansion's length is
    /// unknown here: an argument before every expansion counts from the
    /// front, one after every expansion from the back, which a candidate
    /// with a pack or a defaulted parameter leaves unknown. A named argument
    /// is placed by its name; one before `i` stops the count from the front,
    /// one after it the count from the back.
    ///
    /// With `recv` the parameter is read at the receiver's own arguments
    /// first (`push(v: T)` on a `[Box<i64>]` takes a `Box<i64>`), and with
    /// `expect`, the type the call is expected to have, at what that binds in
    /// the result the call is written to produce (_read_slot; `seed` is the
    /// record a construction infers, else the callee's return type).
    priv fn _agreed_param_type(self,
                               all:          [const *Decl;],
                               list:         FrozenList<*Expr>,
                               i:            usize,
                               has_receiver: bool,
                               recv:         *Type? = &null,
                               seed:         *Type? = &null,
                               expect:       *Type? = &null) -> *Type? {
        var ts: [*Type]
        if !self._slot_types(
            all,
            list,
            i,
            has_receiver,
            &ts,
            recv,
            seed,
            expect,
        ) {
            return &null
        }

        for var k: usize = 1; k < ts.size(); ++k {
            if ts[k] != ts[0] {
                return &null
            }
        }

        return if (ts.size() == 0) => &null else => ts[0]
    }

    /// The parameter type each candidate in `all` has at argument `i`, one
    /// per candidate, appended to `out`; false when some candidate has none
    /// that is known (the rest of _agreed_param_type's rules).
    priv fn _slot_types(self,
                        all:          [const *Decl;],
                        list:         FrozenList<*Expr>,
                        i:            usize,
                        has_receiver: bool,
                        out:          *[*Type],
                        recv:         *Type? = &null,
                        seed:         *Type? = &null,
                        expect:       *Type? = &null) -> bool {
        var front = true
        var back  = true
        for var k: usize = 0; k < list.size(); ++k {
            var *ek = list[k]
            if is_null_addr(ek) {
                continue
            }

            var open = named_call_arg_value(ek) != &null
                || isa_and_present<PackExpansionExpr>(
                    self.dyn()->tu.strip_parens(ek),
                )

            if open && k <= i {
                front = false
            }

            if open && k >= i {
                back = false
            }
        }

        // a named argument reaches the parameter of its name, wherever it is
        var name = ""
        var *ei  = list[i]
        if !is_null_addr(ei) && named_call_arg_value(ei) != &null {
            name = self.dyn()->sc->ctx->get_spelling(
                cast<NamedArgExpr>(ei)->name,
            )
        }

        if name == "" && !front && !back {
            return false
        }

        for var d: usize = 0; d < all.size(); ++d {
            var *f? = dyn_cast_if_present<FunctionDecl>((all)[d])
            if f == &null || f->ffi_c_variadic {
                return false
            }

            // The receiver is no argument here: its `self` is not counted.
            var view: [*ParamDecl]
            for var j: usize = 0; j < f->params.size(); ++j {
                var *p? = f->params[j]
                if p == &null || (view.size() == 0 && p->is_self && has_receiver) {
                    continue
                }

                view.push(unwrap!(p))
            }

            var at = usize::MAX
            if name != "" {
                for var j: usize = 0; j < view.size(); ++j {
                    if !view[j]->is_pack && self.dyn()->tu.param_name(view[j]) == name {
                        at = j
                    }
                }
            } else if front {
                for var j: usize = 0; j <= i && j < view.size(); ++j {
                    if view[j]->is_pack {
                        return false
                    }
                }

                at = i
            } else {
                for var j: usize = 0; j < view.size(); ++j {
                    if view[j]->is_pack || view[j]->default_val != &null || view[j]->has_default {
                        return false
                    }
                }

                if list.size() - i > view.size() {
                    return false
                }

                at = view.size() - (list.size() - i)
            }

            if at >= view.size() || view[at]->type_ == &null {
                return false
            }

            var *t? = canon_unqual(unwrap!(view[at]->type_)->canonical)
            if t != &null && t->is_dependent() && (recv != &null || expect != &null) {
                t = self._read_slot(unwrap!(f), unwrap!(t), recv, seed, expect)
            }

            if t == &null || t->is_dependent() {
                return false
            }

            out->push(unwrap!(t))
        }

        return true
    }

    /// Parameter type `t` of `f` read at what a call already knows: the
    /// receiver's own arguments, and what `expect`, the type the call is
    /// expected to have, binds in the result it is written to produce
    /// (OverloadResolution::result_pattern). Null while some parameter in it
    /// is still unbound.
    priv fn _read_slot(self,
                       f:      *FunctionDecl,
                       t:      *Type,
                       recv:   *Type?,
                       seed:   *Type?,
                       expect: *Type?) -> *Type? {
        var sd = Deduction(self.dyn()->sc, &null)
        if recv != &null {
            sd.bind_from_record(canon_unqual(recv))
            // `push` of `[T]` is a member of `extend <T> Vector<T>`: that
            // block's T is the receiver's, as the call's own resolution binds it.
            if !sd.bind_from_extension(f, recv) {
                return &null
            }
        }

        if expect != &null {
            self.dyn()->ovl.bind_expected(
                self.dyn()->ovl.result_pattern(f, seed),
                expect,
                &sd,
            )
        }

        return sd.substitute(t)
    }

    /// An argument that is a call or a braced initializer (`P { v: 7 }`) is
    /// typed here, with the type its place takes as its expected type, where every candidate agrees on that type
    /// (_agreed_param_type): `take(Box(7))` at `b: Box<i64>`, `bs.push(Box(3))`
    /// on a `[Box<i64>]`, `Box(Box(6))` at `Box<Box<i64>>`. arg_info finds
    /// it typed. Any other argument, and one whose place the candidates
    /// disagree on, is typed with nothing expected. A dotted variant is one:
    /// overload resolution ranks it by its name (dotted_variant_shape).
    priv fn _type_call_args(self,
                            list:         FrozenList<*Expr>,
                            cands:        [const *Decl;],
                            has_receiver: bool,
                            recv:         *Type?,
                            seed:         *Type?,
                            expect:       *Type?,
                            amb:          *[*Decl]) {
        for var i: usize = 0; i < list.size(); ++i {
            var *e = list[i]
            if is_null_addr(e) {
                continue
            }

            var v: *Expr? = named_call_arg_value(e)
            if v == &null {
                v = e
            }

            var s: *Expr? = self.dyn()->tu.strip_parens(v)
            var ni: *NamedInitializerExpr? = dyn_cast_if_present<NamedInitializerExpr>(
                s,
            )

            var c:     *CallExpr? = dyn_cast_if_present<CallExpr>(s)
            var braced            = ni != &null && !ni->is_dotted
            if (c == &null && !braced) || self.dyn()->is_memoized(unwrap!(v)) {
                continue
            }

            var *want? = self._agreed_param_type(
                cands,
                list,
                i,
                has_receiver,
                recv,
                seed,
                expect,
            )

            if want != &null {
                self.dyn()->type_of(v, want)
                continue
            }

            // only a call can be tried at several types
            if c == &null {
                continue
            }

            // Candidates that disagree on this place (`take(Box<i64>)` and
            // `take(Box<f64>)`): the call is typed once, and tries each of
            // their types to see which it can be.
            var ts: [*Type]
            if !self._slot_types(
                cands,
                list,
                i,
                has_receiver,
                &ts,
                recv,
                seed,
                expect,
            ) {
                continue
            }

            self._alts.clear()
            for var k: usize = 0; k < ts.size(); ++k {
                var seen = false
                for var m: usize = 0; m < self._alts.size(); ++m {
                    seen = seen || self._alts[m] == ts[k]
                }

                if !seen {
                    self._alts.push(ts[k])
                }
            }

            if self._alts.size() > 1 {
                self._alts_node = c
                self.dyn()->type_of(v, &null)
                self._note_ambiguous(c, cands, ts, amb)
            }

            self._alts_node = &null
        }
    }

    /// Argument `c` could be the parameter type of more than one candidate
    /// (_single_hit): the call is ambiguous at it, since each of those
    /// candidates takes it at a type of its own, the default type's candidate
    /// included, as a bare literal at the same parameters is. Their `cands`
    /// are appended to `out`, once per call.
    priv fn _note_ambiguous(self, c: *CallExpr, cands: [const *Decl;], ts: [*Type], out: *[*Decl]) {
        if self._alt_hits_node != c {
            return
        }

        self._alt_hits_node = &null
        if out->size() > 0 {
            return
        }

        for var k: usize = 0; k < cands.size() && k < ts.size(); ++k {
            for var m: usize = 0; m < self._alt_hits.size(); ++m {
                if ts[k] == self._alt_hits[m] {
                    out->push(cands[k])
                    break
                }
            }
        }
    }

    /// SC064E for call `n` of `name`: the argument fits each of `amb`.
    priv fn _report_alt_ambiguity(self, n: *CallExpr, const name: string, amb: *[*Decl]) {
        self.dyn()->ovl.report_ambiguous_among(
            amb,
            n->range,
            name.copy(),
            "an argument can take the parameter type of each of these candidates: write its type arguments to choose",
        )

        self.dyn()->poison_only(n)
    }

    /// The types `n` may be expected to have (_alts), appended to `out`,
    /// when _type_call_args left them for this call; then no call has them.
    priv fn _take_alts(self, n: *CallExpr, out: *[*Type]) {
        if self._alts_node != n {
            return
        }

        for var k: usize = 0; k < self._alts.size(); ++k {
            out->push(self._alts[k])
        }

        self._alts_node = &null
    }

    /// The one of `alts` that construction `n` of `seed` can be, with
    /// `args` as they are: resolved once at each, nothing reported, and the
    /// instance it infers is that type. Null when none or several can: the
    /// construction is then typed with nothing expected, as it always was.
    priv fn _trial_ctor(self,
                        cands: *[*Decl],
                        args:  *[ArgInfo],
                        seed:  *Type,
                        owner: *Decl,
                        n:     *CallExpr,
                        alts:  *[*Type]) -> *Type? {
        var hits: [*Type]
        for var k: usize = 0; k < alts->size(); ++k {
            var listed = false
            self.dyn()->sc->diag->push_suppress()
            self.dyn()->ovl.trial = true
            var t: *Type? = self.dyn()->ovl.infer_construction(
                cands,
                args,
                seed,
                owner,
                n->range,
                self.dyn()->tu.decl_name(owner),
                &listed,
                (*alts)[k],
            )

            self.dyn()->ovl.trial = false
            self.dyn()->sc->diag->pop_suppress()
            if !listed && canon_unqual(t) == (*alts)[k] {
                hits.push((*alts)[k])
            }
        }

        return self._single_hit(n, &hits)
    }

    /// _trial_ctor for a call: the call resolves at each of `alts`
    /// (_resolve_with) and the type of its winner's result is that type.
    /// A call that returns its own generic parameter (`id(1)`) takes a
    /// literal at the types of its own kind only (_narrow_to_literal_kind).
    priv fn _trial_call(self,
                        n:            *CallExpr,
                        all:          *[*Decl],
                        args:         *[ArgInfo],
                        has_receiver: bool,
                        recv:         *Type?,
                        const name:   string,
                        defer:        bool,
                        qual:         *Type?,
                        alts:         *[*Type]) -> *Type? {
        var hits:       [*Type]
        var gives_param         = false
        for var k: usize = 0; k < alts->size(); ++k {
            var r: OvlResult = self._trial_resolve(
                n,
                all,
                args,
                has_receiver,
                recv,
                name,
                defer,
                qual,
                (*alts)[k],
            )

            if r.outcome != OvlOutcome::Selected || r.decl == &null {
                continue
            }

            var rt: *Type? = self.call_result_type(unwrap!(r.decl), &r)
            if canon_unqual(rt) == (*alts)[k] {
                hits.push((*alts)[k])
                gives_param = gives_param
                    || isa_and_present<GenericParamType>(
                        canon_unqual(self.dyn()->fn_return_type(r.decl)),
                    )
            }
        }

        if gives_param && hits.size() > 1 {
            var r: OvlResult = self._trial_resolve(
                n,
                all,
                args,
                has_receiver,
                recv,
                name,
                defer,
                qual,
                &null,
            )

            if r.outcome == OvlOutcome::Selected && r.decl != &null {
                self._narrow_to_literal_kind(
                    canon_unqual(self.call_result_type(unwrap!(r.decl), &r)),
                    &hits,
                )
            }
        }

        return self._single_hit(n, &hits)
    }

    /// Call `n` resolved once with `ex` expected, nothing reported.
    priv fn _trial_resolve(self,
                           n:            *CallExpr,
                           all:          *[*Decl],
                           args:         *[ArgInfo],
                           has_receiver: bool,
                           recv:         *Type?,
                           const name:   string,
                           defer:        bool,
                           qual:         *Type?,
                           ex:           *Type?) -> OvlResult {
        self.dyn()->sc->diag->push_suppress()
        self.dyn()->ovl.trial = true
        var r: OvlResult = self._resolve_with(
            n,
            all,
            args,
            has_receiver,
            recv,
            name,
            defer,
            qual,
            ex,
        )

        self.dyn()->ovl.trial = false
        self.dyn()->sc->diag->pop_suppress()
        return r
    }

    /// A call that returns its own generic parameter has the type its
    /// literals deduce, `dt`, so it competes only among the candidates of
    /// that kind: an integer for an integer literal (the literal's own
    /// `i32` among them, so `i32` beside `i64` is ambiguous), a float for a
    /// float literal, where `dt` (`f64`) beats the other floats as it does
    /// for a bare float literal. A `dt` that is no number leaves `hits` as
    /// they are; with no hit of its kind the call is typed by its own
    /// deduction and ranked as a typed argument is.
    priv fn _narrow_to_literal_kind(self, dt: *Type?, hits: *[*Type]) {
        var is_int = self.dyn()->tu.is_integer(dt)
        var is_flt = self.dyn()->tu.is_float(dt)
        if !is_int && !is_flt {
            return
        }

        var kept: [*Type]
        for var k: usize = 0; k < hits->size(); ++k {
            if self.dyn()->tu.is_integer((*hits)[k]) == is_int
                && self.dyn()->tu.is_float((*hits)[k]) == is_flt {
                kept.push((*hits)[k])
            }
        }

        if is_flt && kept.size() > 1 {
            for var k: usize = 0; k < kept.size(); ++k {
                if kept[k] == dt {
                    var *own = kept[k]
                    kept.clear()
                    kept.push(own)
                    break
                }
            }
        }

        hits->clear()
        for var k: usize = 0; k < kept.size(); ++k {
            hits->push(kept[k])
        }
    }

    /// The one type of `hits` that call `n` could be, or null. With several
    /// the call is typed with nothing expected, and they are left for
    /// _note_ambiguous.
    priv fn _single_hit(self, n: *CallExpr, hits: *[*Type]) -> *Type? {
        if hits->size() == 1 {
            return (*hits)[0]
        }

        if hits->size() > 1 {
            self._alt_hits.clear()
            for var k: usize = 0; k < hits->size(); ++k {
                self._alt_hits.push((*hits)[k])
            }

            self._alt_hits_node = n
        }

        return &null
    }

    /// Resolve call `n` of `all` and `args` with `ex` the type it is
    /// expected to have (OverloadResolution::expect).
    priv fn _resolve_with(self,
                          n:            *CallExpr,
                          all:          *[*Decl],
                          args:         *[ArgInfo],
                          has_receiver: bool,
                          recv:         *Type?,
                          const name:   string,
                          defer:        bool,
                          qual:         *Type?,
                          ex:           *Type?) -> OvlResult {
        // Not an OvlCallScope: `r` would then need a declared type ahead of
        // the scope, which makes every call below it a checked one through
        // a duck-typed receiver (TODO(DUCK-GENERIC)); resolve writes none of
        // the context, so restoring call_syntax alone is the whole restore.
        var outer_cs     = self.dyn()->ovl.call_syntax
        var outer_callee = self.dyn()->ovl.call_callee
        var outer_call   = self.dyn()->ovl.call_expr
        var outer_expect = self.dyn()->ovl.expect
        self.dyn()->ovl.call_syntax = true
        self.dyn()->ovl.call_callee = n->callee
        self.dyn()->ovl.call_expr   = n
        self.dyn()->ovl.expect      = ex
        var r: OvlResult = self.dyn()->ovl.resolve_mixed(
            all,
            args,
            has_receiver,
            &null,
            &null,
            n->range,
            name.copy(),
            recv,
            defer,
            qual,
        )

        self.dyn()->ovl.call_syntax = outer_cs
        self.dyn()->ovl.call_callee = outer_callee
        self.dyn()->ovl.call_expr   = outer_call
        self.dyn()->ovl.expect      = outer_expect
        return r
    }

    /// The first `impl` bound on `f`'s type pack that the forwarded pack
    /// `x` does not meet, or null when `f` may take the expansion: no
    /// Kairo generic function, no type pack, or every bound on it met.
    priv fn _unmet_pack_bound(self, f: *FunctionDecl?, x: *Type) -> *ConstraintExpr? {
        if f == &null || f->generic_params.size() == 0 || decl_is_imported(unsafe (f as *Decl)) {
            return &null
        }

        var pg: *GenericParamType? = null
        for var i: usize = 0; i < f->params.size(); ++i {
            var *tp? = param_type_pack_param(f->params[i])
            if tp != &null {
                pg = tp
            }
        }

        if pg == &null {
            return &null
        }

        var ks = self._impl_bounds_of(f)
        for var i: usize = 0; i < ks.size(); ++i {
            var *k                    = ks[i]
            var kid: *NamedIdentExpr? = dyn_cast<NamedIdentExpr>(k->lhs)
            if kid == &null || is_null_addr(k->rhs) || k->rhs->canonical == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<GenericParamDecl>(kid->resolved_decl)
            if gp == &null || gp->index != pg->param_index {
                continue
            }

            if !self._param_meets(x, canon_unqual(k->rhs->canonical)) {
                return k
            }
        }

        return &null
    }

    /// Whether the caller's parameter type `x` promises `iface` through
    /// its bounds: the interface itself (at any arguments: a dependent
    /// mismatch is the instance's), or one deriving it. A `derives` bound is
    /// taken on trust: whether the base conforms is not read here. With
    /// `base`, `iface` is a base class and only `x`'s `derives` bounds
    /// promise it, the same way: the class, or one deriving it.
    fn _param_meets(self, x: *Type?, iface: *Type?, base: bool = false) -> bool {
        var bbs: [*Type] = self.dyn()->tu.bound_bases(unwrap!(x))
        if !base && bbs.size() > 0 {
            return true
        }

        var *want? = if (isa_and_present<RecordType>(iface)) => (cast<RecordType>(unwrap!(iface))->decl) else => &null
        if want == &null {
            return true
        }

        var bis: [*Type] = if (base) => (self.dyn()->tu.bound_bases(unwrap!(x))) else => (self.dyn()->tu.bound_ifaces(unwrap!(x)))
        var subst = Substitution(self.dyn()->sc)
        for var i: usize = 0; i < bis.size(); ++i {
            var *bi? = canon_unqual(bis[i])
            if bi == &null {
                continue
            }

            if bi == iface {
                return true
            }

            if isa_and_present<RecordType>(bi)
                && NameLookup::representative(
                    cast_present<RecordType>(bi)->decl,
                ) == NameLookup::representative(want) {
                return true
            }

            if subst.derives_from(bi, iface) {
                return true
            }
        }

        return false
    }

    /// R051E for an unbounded `cgp` (with the fix-it adding the bound when
    /// `fixit`), R025E when it has bounds and none is `iface`:
    /// ExprTyper::needs_bound's split, for a call instead of an operator.
    /// `more` are the unmet bounds of the set's other candidates, one note
    /// each. A `derives` bound `k` names the base class `iface` the same way.
    priv fn _report_forwarded(self,
                              at:    SourceRange,
                              owner: *Decl,
                              k:     *ConstraintExpr,
                              cgp:   *GenericParamDecl,
                              xt:    *Type?,
                              iface: *Type?,
                              more:  [const *ConstraintExpr;],
                              fixit: bool) {
        var pname         = self.dyn()->tu.decl_name(cgp)
        var fname         = self.dyn()->tu.decl_name(owner)
        var is            = self.dyn()->tu.str(iface)
        var x             = cgp->range
        var bis:  [*Type] = self.dyn()->tu.bound_ifaces(xt)
        var bbs:  [*Type] = self.dyn()->tu.bound_bases(unwrap!(xt))

        var bounded = bis.size() > 0 || bbs.size() > 0
        var kw      = if (k->is_derives()) => ("derives") else => ("impl")
        var verb    = if (k->is_derives()) => ("derive") else => ("implement")
        var by  = if (k->is_derives()) => ("a class") else => ("an interface")
        var msg = f"'{fname}' needs '{pname}' to {verb} '{is}'"
        if bounded {
            var b = self.dyn()->sc->diag->report(
                DiagID::R025E,
                at.start,
                f"{msg}; none of the bounds of '{pname}' does",
            )

            b.first(at)
            b.note(k->range.start, "required by this bound")->child_first(
                k->range,
            )

            for var i: usize = 0; i < more.size(); ++i {
                b.note(more[i]->range.start, "required by this bound")->child_first(
                    more[i]->range,
                )
            }

            b.note(
                x.start,
                f"'{pname}' is declared here; bound it '{kw} {is}' too, or by {by} that derives it (a second bound is written 'requires {pname} {kw} {is}')",
            )->child_first(x)
            b.emit()
        } else {
            var b = self.dyn()->sc->diag->report(
                DiagID::R051E,
                at.start,
                msg.copy(),
            )

            b.first(at)
            b.note(k->range.start, "required by this bound")->child_first(
                k->range,
            )

            for var i: usize = 0; i < more.size(); ++i {
                b.note(more[i]->range.start, "required by this bound")->child_first(
                    more[i]->range,
                )
            }

            self.dyn()->no_bound_note(&b, cgp)

            if fixit {
                b.insert(x.end, f" {kw} {is}", f"bound '{pname}' by '{is}'")
            }

            b.emit()
        }
    }

    /// A conjunct of `owner`'s clause that the bounds of `cgp`, the
    /// caller's parameter, do not grant (ConformanceChecking::
    /// ungranted_conjunct): R051E when `cgp` is unbounded, R025E when its
    /// bounds grant none of the conjunct's operands. No fix-it: which bound
    /// to add is the author's choice.
    priv fn _report_ungranted(self,
                              at:    SourceRange,
                              owner: *Decl,
                              part:  *Expr,
                              cgp:   *GenericParamDecl,
                              xt:    *Type?) {
        var pname         = self.dyn()->tu.decl_name(cgp)
        var name          = self.dyn()->tu.decl_name(owner)
        var x             = cgp->range
        var bis:  [*Type] = self.dyn()->tu.bound_ifaces(xt)

        var bounded = bis.size() > 0
        var msg     = f"'{name}' needs '{pname}' to meet this part of its 'requires' clause"
        if bounded {
            var b = self.dyn()->sc->diag->report(
                DiagID::R025E,
                at.start,
                f"{msg}; none of the bounds of '{pname}' grants it",
            )

            b.first(at)
            b.note(part->range.start, "required by this part of the clause")->child_first(
                part->range,
            )

            b.note(
                x.start,
                f"'{pname}' is declared here; bound it by an interface the clause accepts",
            )->child_first(x)
            b.emit()
        } else {
            var b = self.dyn()->sc->diag->report(
                DiagID::R051E,
                at.start,
                msg.copy(),
            )

            b.first(at)
            b.note(part->range.start, "required by this part of the clause")->child_first(
                part->range,
            )

            self.dyn()->no_bound_note(&b, cgp)
            b.emit()
        }
    }

    /// # the call

    /// `ce` is `x.finally` / `x.op finally`: the callee of the explicit
    /// early destructor call.
    priv fn _is_finally_callee(self, ce: *ChainExpr) -> bool {
        if ce->steps.size() == 0 {
            return false
        }

        var *last = ce->steps.get(ce->steps.size() - 1)
        return last->target == ChainExpr::StepTarget::Operator
            && last->access_kind != ChainExpr::AccessKind::ColonColon
            && last->op_tokens.size() == 1
            && last->op_tokens[0].kind == TokenKind::KwFinally
    }

    /// `x.finally()` (Compiler/Spec/Lowering.md#union-storage-locals): typed
    /// `void`, its receiver typed as a value. Only the shape is checked here;
    /// whether `x` is a local this body can end, and what the call does, is
    /// MoveCheck's (it needs the lifecycle facts and the paths). A receiver
    /// that is not a plain name is never a local, so it is refused here.
    priv fn _type_finally(self, n: *CallExpr, ce: *ChainExpr) -> *Type? {
        var unsafe *v = self.dyn()->tu.builtin(BuiltinKind::Void)
        if n->args.size() > 0 {
            self.dyn()->fail(
                n,
                DiagID::SC382E,
                "'finally()' takes no arguments",
            )

            return &null
        }

        var recv: *Expr? = self.dyn()->tu.strip_parens(ce->base)
        if ce->steps.size() != 1 || recv == &null || !isa<NamedIdentExpr>(recv) {
            var shown = "this receiver"
            if ce->base != &null {
                var rr = unwrap!(ce->base)->range
                if ce->steps.size() > 1 {
                    rr = rr | ce->steps.get(ce->steps.size() - 2)->range
                }

                shown = self.dyn()->sc->ctx->get_spelling(rr)
            }

            self.dyn()->fail(
                n,
                DiagID::SC305E,
                f"finally() has no effect on '{shown}'; only a local variable declared in this body can be ended early",
            )

            return &null
        }

        self.dyn()->type_of(ce->base, &null)
        if unwrap!(ce->base)->is_poisoned() {
            self.dyn()->poison_only(n)
            return &null
        }

        // The callee names the destructor, not a value: typed `void` so no
        // pass after this one meets an untyped node.
        ce->value_category = Expr::ValueCategory::RValue
        self.dyn()->finish(ce, v)
        n->finalize = FinalizeKind::Unchecked
        return v
    }

    fn type_call(self, n: *CallExpr, expected: *Type?) -> *Type? {
        var *held? = self._call_expect
        self._call_expect = expected
        var t: *Type? = self._type_call(n)
        self._call_expect = held
        return t
    }

    priv fn _type_call(self, n: *CallExpr) -> *Type? {
        // An atomic's method, which _atomic_call made the helper's call.
        if n->helper_call != PreambleHelper::None {
            return n->type_
        }

        var callee: *Expr? = self.dyn()->tu.strip_parens(n->callee)
        if callee == &null {
            self.dyn()->fail(n, DiagID::SC093E, "call with no callee")
            return &null
        }

        if self._called_vector_type(n, callee) {
            return &null
        }

        /// ## name
        if isa_and_present<NamedIdentExpr>(callee) {
            var *id = cast_present<NamedIdentExpr>(callee)
            if id->is_poisoned() {
                self.dyn()->poison_only(n)
                return &null
            }

            if id->is_deferred() {
                var cands: [*Decl]
                var cell:  *OverloadCell = unwrap!(id->candidate_cell)
                for var i: usize = 0; i < cell->size(); ++i {
                    var cand: *Decl = unwrap!(cell->get(i))
                    cands.push(cand)
                }

                self._set_explicit(&id->generic_args)
                var cname = self.dyn()->sc->ctx->get_spelling(id->name)
                var rt: *Type? = self._call_candidates(
                    n,
                    &cands,
                    false,
                    &null,
                    cname,
                    id,
                    &null,
                    true,
                )

                var eargs: *[*Type] = &self.dyn()->ovl.explicit_args
                eargs->clear()
                return rt
            }

            // `u32(x)`: the parser admits a primitive before `(`, but Kairo
            // converts with `as` (casting.md), and a type is not callable.
            // N leaves the head unbound on purpose; without this the call
            // would fall to mark_unknown below and type as nothing, silently.
            if is_annotation(id->name.kind) {
                var sp = self.dyn()->sc->ctx->get_spelling(id->name)
                self.dyn()->sc->diag->report(
                    DiagID::SC037E,
                    n->range.start,
                    f"'{sp}' is a type, not a function; convert with 'x as {sp}'",
                ).first(n->range)->emit()
                id->poison()
                n->poison()
                return &null
            }

            // `__builtin_simd_splat<V>(x)` and the other forms, and a
            // lane type called as a constructor: N leaves the
            // name unbound for this.
            if !id->is_bound()
                && is_reserved_lane_name(
                    self.dyn()->sc->ctx->get_spelling(id->name),
                ) {
                return self._lane_form(n, id)
            }

            if !id->is_bound() {
                self.dyn()->mark_unknown(n)
                return &null
            }

            var *d? = id->resolved_decl
            if isa_and_present<FunctionDecl>(d) {
                var cands: [*Decl]
                cands.push(unwrap!(d))

                // An allocation attribute's callee is bound to the first
                // overload of its alloc.k function (AllocSugarDesugar); the
                // others are candidates too, chosen by the operand's type.
                var wk = self.dyn()->sc->well_known
                if wk != &null {
                    var ak = wk->alloc_fn_of(d)
                    if ak != AllocFn::COUNT {
                        for var oi: usize = 1; oi < ALLOC_FN_OVERLOADS; ++oi {
                            var od: *Decl? = wk->alloc_fn(ak, oi)
                            if od != &null {
                                cands.push(unwrap!(od))
                            }
                        }
                    }
                }

                // With more than one, the name is an overload set: unbound
                // for the resolution, which binds it to the winner.
                if cands.size() > 1 {
                    id->resolved_decl = &null
                }

                self._set_explicit(&id->generic_args)
                var cname = self.dyn()->sc->ctx->get_spelling(id->name)

                // A callee an allocation attribute minted is spelled as
                // alloc.k's function over the attribute's own word: a
                // message names what was written, `@alloc`, not `alloc_raw`.
                if wk != &null && wk->alloc_fn_of(d) != AllocFn::COUNT {
                    var written = self._alloc_attr_word(id)
                    if written != "" {
                        cname = LangAttrs::at(written)
                    }
                }

                var rt: *Type? = self._call_candidates(
                    n,
                    &cands,
                    false,
                    &null,
                    cname,
                    id,
                    &null,
                    true,
                )

                if id->resolved_decl == &null {
                    id->resolved_decl = d
                }

                var eargs: *[*Type] = &self.dyn()->ovl.explicit_args
                eargs->clear()
                return rt
            }

            if self.dyn()->tu.is_type_decl(d) {
                var head: *Expr? = self.dyn()->ctor_head
                self.dyn()->ctor_head = callee
                var rec: *Type? = self.dyn()->denoted_type(callee)
                self.dyn()->ctor_head = head
                if rec == &null {
                    // `type G = T::Guard; G(x)`: an alias of a nested type of a
                    // `: type` parameter has no type until an instance names
                    // T, so the construction is the instance's, as written
                    // (like `T::Guard(x)` itself). Poisoning it would make codegen
                    // ICE on a call that is only unknown.
                    if self._dependent_alias(d) {
                        self.dyn()->mark_unknown(n)
                        self._type_args_blind(n)
                        return &null
                    }

                    self.dyn()->poison_only(n)
                    return &null
                }

                return self._ctor_call(n, rec)
            }

            if isa_and_present<GenericParamDecl>(d) {
                // `T<i32>(x)`: the callee is never typed as a name, so its
                // list is refused here
                if self.dyn()->refuse_param_arg_list(id, unwrap!(d)) {
                    self.dyn()->poison_only(n)
                    return &null
                }

                return self._param_ctor_call(
                    n,
                    cast<GenericParamDecl>(unwrap!(d)),
                )
            }

            // A module is not callable. `import A::B::both` with both
            // A/B/both.k and a `both` in A/B.k binds the MODULE (imports.mdx,
            // "Resolution with `::`": the module path is tried first), and the
            // call reached codegen as CL001E "no member named '_'".
            if isa_and_present<ModuleDecl>(d) {
                var sp = self.dyn()->sc->ctx->get_spelling(id->name)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC062E,
                    n->range.start,
                    f"'{sp}' is a module, not a function",
                )

                b.first(callee->range)
                b.note(
                    unwrap!(d)->range.start,
                    "\x27" + sp + "\x27 is this module: where a module and a declaration share a name, an import path names the module and a braced import (`::{" + sp + "}`) names the declaration",
                )

                b.emit()
                id->poison()
                n->poison()
                self._type_args_blind(n)
                return &null
            }

            // a value: must be a function pointer.
            var vt: *Type? = self.dyn()->type_of(callee, &null)
            return self._call_through(n, vt)
        }

        /// ## chain
        if isa_and_present<ChainExpr>(callee) {
            var *ce = cast_present<ChainExpr>(callee)
            if self._is_finally_callee(ce) {
                return self._type_finally(n, ce)
            }

            // `x[i].m()`: whether the element is written depends on which
            // `m` wins, which needs the receiver typed. A split subscript
            // there provisionally takes its place form (on a mutable container);
            // settle_receiver_subscript keeps it only for a `self` method.
            if ce->base != &null
                && ce->steps.size() > 0
                && ce->steps.get(ce->steps.size() - 1)->access_kind == ChainExpr::AccessKind::Dot
                && member_path(ce, ce->steps.size() - 1) {
                self.dyn()->mark_subscript_use(unwrap!(ce->base), SUB_RECV)
            }

            var head: *Expr? = self.dyn()->ctor_head
            self.dyn()->ctor_head = callee
            self.dyn()->type_of(callee, &null)
            self.dyn()->ctor_head = head
            if !ce->has_optional_chaining() {
                return self._chain_call(n, ce, callee)
            }

            // `x?.f(args)`: the arguments run only once the receiver chain
            // held a value, so they are typed under its `?.` prefixes.
            var before = self.dyn()->flow.safe_call_enter(ce)
            var *r?    = self._chain_call(n, ce, callee)
            self.dyn()->flow.safe_call_leave(&before)
            return r
        }

        /// ## anything else: a fn-pointer value, or a function object, which
        /// is its `op ()`'s receiver: `x[i](a)` settles as `x[i].m(a)` does
        self.dyn()->mark_subscript_use(callee, SUB_RECV)
        var t: *Type? = self.dyn()->type_of(callee, &null)
        if callee->is_poisoned() {
            self.dyn()->poison_only(n)
            return &null
        }

        if !self._is_object(t) {
            self.dyn()->settle_object_subscript(callee, &null)
            return self._call_through(n, callee->type_)
        }

        var *r? = self._call_through(n, t)
        self.dyn()->settle_object_subscript(callee, n->functor_op)
        return r
    }

    /// `t` is a class type, or a C++ reference to one: a call through it is
    /// its `op ()`'s, with the value as the receiver.
    priv fn _is_object(self, t: *Type?) -> bool {
        return isa_and_present<RecordType>(canon_unqual(peel_ref(t)))
    }

    /// ## an atomic's methods

    /// `n.fetch_add(1)`, `ce` its callee: `n` becomes the call of the backend
    /// helper that does it, on the place's address, so what a check knows of
    /// a pointer handed to a call holds for the place.
    priv fn _atomic_call(self, n: *CallExpr, ce: *ChainExpr, info: *ChainInfo) -> *Type? {
        var h     = info->atomic_op
        var *last = ce->steps.get(ce->steps.size() - 1)
        var name  = self.dyn()->sc->ctx->get_spelling(unwrap!(last->name)->name)
        var *at   = unwrap!(info->receiver)
        var *t    = unwrap!(canon_unqual(at))
        self.dyn()->settle_receiver_subscript(
            ce,
            &null,
            h != PreambleHelper::AtomicLoad,
        )

        var synth             = LowerSynth(self.dyn()->sc)
        var *recv?            = synth.chain_receiver(ce)
        var params            = atomic_params(h)
        var n_values          = atomic_values(h)
        var given:   [*Expr?]
        var dot               = last->access_kind == ChainExpr::AccessKind::Dot
        var why = self._atomic_place_reason(h, name, at, dot, recv)
        if why.size() == 0 && !self._atomic_args(n, params, n_values, &given) {
            var shape = ""
            for var i: usize = 0; i < params.size(); ++i {
                shape += (if (i > 0) => (", ") else => "") + params[i]
            }

            why = f"'{name}' of an atomic takes ({shape}); only a memory order may be left out"
        }

        if why.size() > 0 {
            self._type_args_blind(n)
            self.dyn()->fail(n, DiagID::SC515E, why)
            return &null
        }

        // A pointer moves by a signed count of elements.
        var moves = (h == PreambleHelper::AtomicFetchAdd || h == PreambleHelper::AtomicFetchSub)
            && self.dyn()->tu.pointee(t) != &null
        var bad           = false
        var args: [*Expr]
        args.push(if (dot) => (synth.addr_of(unwrap!(recv))) else => unwrap!(recv))
        for var i: usize = 0; i < n_values; ++i {
            var *a  = unwrap!(given[i])
            var out = i == 0 && atomic_exchanges(h)
            var *want? =      if (out) => (self.dyn()->sc->types->pointer(t))
                         else if (moves) => (self.dyn()->tu.builtin(
                             BuiltinKind::ISize,
                         ))
                         else => t
            self.dyn()->type_of(a, want)
            if a->is_poisoned() {
                bad = true
                continue
            }

            if moves && self.dyn()->tu.is_integer(self.dyn()->tu.as_value(a->type_)) {
                var *c = synth.cast_to(a->range, a, want, CastMode::Default)
                self.dyn()->finish(c, want)
                args.push(c)
                continue
            }

            if !self.dyn()->check_convertible(a, want) {
                bad = true
                continue
            }

            args.push(a)
        }

        // After every value is typed: `&e`, the value expected, is written by
        // a failed exchange, and the pointer goes no further.
        for var i: usize = 0; !bad && i < n_values; ++i {
            var *e? = if (i == 0 && atomic_exchanges(h)) => (mode_marker_operand(
                          given[i],
                      ))
                      else => &null
            if e != &null {
                self.dyn()->flow.inout_arg(e, given[i])
            } else {
                self.dyn()->flow.pass_pointer(given[i], unwrap!(given[i])->type_)
            }
        }

        var orders: [u64]
        for var i = n_values; i < params.size(); ++i {
            var o = if (i == n_values) => (ORDER_SEQ_CST) else => atomic_failure(orders[0])
            if given[i] != &null
                && !self._atomic_order(h, name, unwrap!(given[i]), i > n_values, &o) {
                bad = true
            }

            orders.push(o)
        }

        if bad {
            self.dyn()->poison_only(n)
            return &null
        }

        // Sequentially consistent is the helper's own default.
        var *order? = &null as *Type?
        if orders[0] != ORDER_SEQ_CST || orders[orders.size() - 1] != ORDER_SEQ_CST {
            order = self.dyn()->sc->types->value_arg(
                false,
                if (atomic_exchanges(h)) => (LowerTargets::atomic_orders(
                    orders[0],
                    orders[1],
                ))
                else => orders[0],
            )
        }

        var *r? = t
        if h == PreambleHelper::AtomicStore {
            r = self.dyn()->tu.builtin(BuiltinKind::Void)
        } else if atomic_exchanges(h) {
            r = self.dyn()->tu.builtin(BuiltinKind::Bool)
        }

        var *made = cast<CallExpr>(
            synth.preamble_call(
                n->range,
                h,
                args,
                order,
                r,
                Expr::ValueCategory::RValue,
            ),
        )

        // What is made here is typed here: the walk that visits `n` next would
        // look the helper's name up.
        made->callee->value_category = Expr::ValueCategory::RValue
        self.dyn()->finish(
            made->callee,
            self.dyn()->tu.builtin(BuiltinKind::Void),
        )

        if !self.dyn()->is_memoized(unwrap!(recv)) {
            self.dyn()->finish(unwrap!(recv), recv->type_)
        }

        if !self.dyn()->is_memoized(args[0]) {
            self.dyn()->finish(args[0], args[0]->type_)
        }

        // `desired:` written ahead of `expected` runs first: the arguments stay
        // as written, and CallLowering places them.
        if atomic_exchanges(h) && self._written_first(n, given[1], given[0]) {
            args = [args[0], args[2], args[1]]
            var places = ListBuilder<i32>(self.dyn()->sc->ctx)
            places.push(0)
            places.push(2)
            places.push(1)
            places.freeze_into(&n->arg_map)
        }

        var list = ListBuilder<*Expr>(self.dyn()->sc->ctx)
        for var i: usize = 0; i < args.size(); ++i {
            list.push(args[i])
        }

        list.freeze_into(&n->args)
        n->callee         = made->callee
        n->helper_call    = h
        n->helper_arg     = order
        n->value_category = Expr::ValueCategory::RValue
        return r
    }

    /// Why the atomic method `h` is not called on a place of type `at`, "" when
    /// it is. `recv` is what the method is taken from, by `.` (`dot`) or `->`.
    priv fn _atomic_place_reason(self,
                                 h:          PreambleHelper,
                                 const name: string,
                                 at:         *Type,
                                 dot:        bool,
                                 recv:       *Expr?) -> string {
        var shown = self.dyn()->tu.str(at)
        var needs = atomic_needs(h, at)
        if needs.size() > 0 {
            return f"'{name}' needs an atomic of {needs}; this one is '{shown}'"
        }

        var *p? = self.dyn()->tu.pointee(canon_unqual(at))
        if (h == PreambleHelper::AtomicFetchAdd || h == PreambleHelper::AtomicFetchSub)
            && p != &null
            && self.dyn()->tu.is_void(p) {
            return f"'{name}' moves a pointer by elements, and a '{shown}' has none of a known size"
        }

        if h != PreambleHelper::AtomicLoad && canon_has_const(at) {
            return f"'{name}' writes the atomic, and a '{shown}' is only read"
        }

        if dot && (recv == &null || recv->value_category != Expr::ValueCategory::LValue) {
            return f"'{name}' needs an atomic with an address; this one is part of a temporary"
        }

        return ""
    }

    /// The argument `a` of `n` is written ahead of the argument `b`.
    priv fn _written_first(self, n: *CallExpr, a: *Expr?, b: *Expr?) -> bool {
        for var i: usize = 0; i < n->args.size(); ++i {
            var *v?  = named_call_arg_value(n->args[i])
            var *at? = if (v != &null) => (v) else => n->args[i]
            if at == a || at == b {
                return at == a
            }
        }

        return false
    }

    /// The arguments of `n` by parameter, null for one left out. False when
    /// they are not what `params` takes, whose first `n_values` are required.
    priv fn _atomic_args(self,
                         n:            *CallExpr,
                         const params: [string],
                         n_values:     usize,
                         given:        *[*Expr?]) -> bool {
        for var i: usize = 0; i < params.size(); ++i {
            given->push(&null)
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *v?         = named_call_arg_value(n->args[i])
            var slot: usize = 0
            if v != &null {
                var label = self.dyn()->sc->ctx->get_spelling(
                    cast<NamedArgExpr>(n->args[i])->name,
                )

                while slot < params.size() && params[slot] != label {
                    slot += 1
                }
            } else {
                while slot < params.size() && (*given)[slot] != &null {
                    slot += 1
                }
            }

            if slot == params.size() || (*given)[slot] != &null {
                return false
            }

            (*given)[slot] = if (v != &null) => (v) else => n->args[i]
        }

        for var i: usize = 0; i < n_values; ++i {
            if (*given)[i] == &null {
                return false
            }
        }

        return true
    }

    /// The memory order `e` of the atomic method `h` (`failure`: that of a
    /// failed exchange, where `*o` comes in as the strongest it may be), left
    /// in `*o`. False when it is none `h` takes, which is reported.
    priv fn _atomic_order(self,
                          h:          PreambleHelper,
                          const name: string,
                          e:          *Expr,
                          failure:    bool,
                          o:          *u64) -> bool {
        var none: [*Type]
        self.dyn()->type_of(
            e,
            self.dyn()->tu.lang_record(WellKnownType::MemoryOrder, &none),
        )

        if e->is_poisoned() {
            return false
        }

        var why = ""
        var *en? = if (self.dyn()->tu.is_lang(
                       e->type_,
                       WellKnownType::MemoryOrder,
                   )) => (dyn_cast_if_present<EnumDecl>(
                       self.dyn()->tu.record_decl(e->type_),
                   ))
                   else => &null
        var *v? = if (en != &null) => (memory_order_of(&self.dyn()->tu, unwrap!(en), e))
                  else => &null
        if en == &null {
            why = f"a memory order is a 'MemoryOrder', not '{self.dyn()->tu.str(e->type_)}'"
        } else if v == &null {
            why = "the memory order must be a constant"
        } else if atomic_refuses(h, failure, v->index as u64) {
            var what = if (failure) => ("a failed exchange") else => f"'{name}'"
            why = f"{what} cannot take MemoryOrder::{self.dyn()->tu.decl_name(v)}"
        } else if failure && v->index as u64 > *o {
            why = "the failure order cannot be stronger than the success order"
        }

        if why.size() > 0 {
            self.dyn()->fail(e, DiagID::SC515E, why)
            return false
        }

        // The discriminants are the positions.
        *o = unwrap!(v)->index as u64
        return true
    }

    /// A call whose callee is the chain `ce` (`callee`), just typed.
    priv fn _chain_call(self, n: *CallExpr, ce: *ChainExpr, callee: *Expr) -> *Type? {
        if callee->is_poisoned() {
            self.dyn()->poison_only(n)
            return &null
        }

        var info_or: *ChainInfo? = self.dyn()->chain_info(ce)
        // No method to settle a receiver subscript against (a `fn`
        // value called through a field, an unknown callee): it is read.
        if info_or == &null {
            self.dyn()->settle_receiver_subscript(ce, &null)
            self.dyn()->mark_unknown(n)
            self._type_args_blind(n)
            return &null
        }

        var info: *ChainInfo = unwrap!(info_or)
        if info->atomic_op != PreambleHelper::None {
            return self._atomic_call(n, ce, info)
        }

        var ccands: *[*Decl] = &info->callable_cands
        var object = ccands->size() == 0
            && !info->last_is_type
            && !info->unknown
            && self._is_object(callee->type_)

        if ccands->size() == 0 && !object {
            self.dyn()->settle_receiver_subscript(ce, &null)
        }

        if info->last_is_type {
            var rec: *Type? = self.dyn()->denoted_type(callee)
            if rec == &null {
                self.dyn()->poison_only(n)
                return &null
            }

            return self._ctor_call(n, rec)
        }

        if ccands->size() > 0 {
            var *last = ce->steps.get(ce->steps.size() - 1)
            var nm    = "<operator>"
            if last->name != &null {
                nm = self.dyn()->sc->ctx->get_spelling(unwrap!(last->name)->name)
            }

            self._set_explicit(&last->generic_args)
            self.dyn()->ovl.recv_cat = info->receiver_cat
            var r: *Type? = self._call_candidates(
                n,
                ccands,
                info->has_receiver,
                info->receiver,
                nm,
                &null,
                last,
            )

            var eargs: *[*Type] = &self.dyn()->ovl.explicit_args
            eargs->clear()
            self.dyn()->ovl.recv_cat = Expr::ValueCategory::LValue
            if !n->is_poisoned() {
                self.dyn()->settle_receiver_subscript(ce, last->resolved_decl)

                // A subscript receiver typed as its place form for the
                // call (`v[1..3]` on a mutable `[T;]`) and moved to its
                // read form by a method that reads (`[const T;]`): the
                // call is resolved again on the read form, so a generic
                // extension's parameters are deduced from the receiver
                // C++ is handed (`T := const X`), not from the place.
                // An extension of `Slice<T>` applies to the read form as
                // it is; a record's own member is looked up again on the
                // read form's record, which may specialize it.
                // Not for a member reached through a conversion or an
                // array's view (hop_type): its receiver is that result,
                // never the subscript's own type.
                // A C++ subscript (`m[k]` on a DenseMap) is a `V&`: the
                // chain's receiver is its referee (MemberTyping peels
                // it), and so is the form compared and resolved here,
                // or `[T]&` never unifies with an `extend <T> [T]`.
                var rb:  *Expr? = self.dyn()->tu.strip_parens(ce->base)
                var rbt: *Type? = null
                if rb != &null {
                    rbt = peel_ref(rb->type_)
                }

                var sel:    *Decl?        = last->resolved_decl
                var sel_dc: *DeclContext? = null
                if sel != &null {
                    sel_dc = unwrap!(sel)->semantic_dc
                }

                var again = ce->steps.size() == 1
                    && last->hop_type == &null
                    && sel_dc != &null
                    && rb != &null
                    && isa<SubscriptExpr>(rb)
                    && rbt != &null
                    && info->receiver != &null
                    && canon_unqual(rbt) != canon_unqual(info->receiver)

                // A record's own member was found on the place form's
                // record; the read form may be a specialization with a
                // member of that name of its own (`[const T;]`), so the
                // name is looked up on the read form, and the call is
                // resolved again only when that finds other declarations.
                var rcands: *[*Decl] = ccands
                var fresh:  [*Decl]
                if again && unwrap!(sel_dc)->dc_kind != DeclContextKind::Extension {
                    again = false
                    var imm = u32::MAX
                    if last->name != &null {
                        imm = self.dyn()->sc->ctx->get_ident_imm(unwrap!(last->name)->name)
                    }

                    if imm != u32::MAX {
                        self.dyn()->ml.lookup(
                            self.dyn()->tu.strip_nullable(rbt),
                            DeclName::ident(imm),
                            &fresh,
                        )

                        var same = fresh.size() == ccands->size()
                        for var i: usize = 0; same && i < fresh.size(); ++i {
                            same = fresh[i] == (*ccands)[i]
                        }

                        again = fresh.size() > 0 && !same

                        rcands = &fresh
                    }
                }

                if again {
                    self._set_explicit(&last->generic_args)
                    self.dyn()->ovl.recv_cat = info->receiver_cat
                    // the step binds the winner only while it has none
                    last->resolved_decl = &null
                    r = self._call_candidates(
                        n,
                        rcands,
                        info->has_receiver,
                        rbt,
                        nm,
                        &null,
                        last,
                    )

                    if last->resolved_decl == &null {
                        last->resolved_decl = sel
                    }

                    eargs->clear()
                    self.dyn()->ovl.recv_cat = Expr::ValueCategory::LValue
                }
            }

            if ce->has_optional_chaining() {
                return self._safe_call_result(n, r)
            }

            return r
        }

        if info->unknown {
            self.dyn()->mark_unknown(n)
            self._type_args_dependent(n)
            return &null
        }

        // `x?.cb(args)`, `cb` a function-pointer field: the chain's `T?`
        // is the null `?.` adds, so the call runs on the field's own
        // type and the result is the safe call's. A field that is itself
        // nullable keeps its null, and calling it is the nullness error.
        if ce->has_optional_chaining() && ce->steps.size() > 0 {
            var *own? = ce->steps.get(ce->steps.size() - 1)->resolved_type
            if own != &null && self.dyn()->tu.nullable_inner(own) == &null {
                return self._safe_call_result(n, self._call_through(n, own))
            }
        }

        var *r? = self._call_through(n, callee->type_)
        if object {
            self.dyn()->settle_receiver_subscript(ce, n->functor_op)
        }

        return r
    }

    /// ## a class's own allocator

    /// `x?.f(args)` whose call typed `r`: the expression is `if x? =>
    /// x.f(args) else null` (Compiler/Spec/Nullables.md#safe-access), so `R?`, and `R` itself when
    /// it is already nullable (the one flattening, 1.5). A `void` method is
    /// a statement either way; a `-> !` one is `void` too, since on null
    /// the expression completes. `r` is kept on the node for the lowering.
    priv fn _safe_call_result(self, n: *CallExpr, r: *Type?) -> *Type? {
        if r == &null || n->is_poisoned() {
            return r
        }

        n->safe_result = r
        if self.dyn()->tu.is_never(r) || self.dyn()->tu.is_builtin(r, BuiltinKind::Void) {
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        if r->is_dependent() || r->is_instantiation_dependent() {
            if self.dyn()->tu.nullable_inner(r) != &null {
                return r
            }

            return self.dyn()->sc->types->nullable(r)
        }

        if self.dyn()->tu.nullable_inner(self.dyn()->tu.as_value(r)) != &null {
            return self.dyn()->tu.as_value(r)
        }

        return self.dyn()->sc->types->nullable(self.dyn()->tu.as_value(r))
    }

    /// `t` is an interface's own type: `I` as a call's qualifier.
    priv fn _is_interface_type(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var d = self.dyn()->tu.record_decl(canon_unqual(t))
        return d != &null
            && isa_and_present<InterfaceDecl>(
                NameLookup::representative(self.dyn()->tu.pattern_of(d)),
            )
    }

    /// `d` is none of `cands` (as a `where` group's lead and as a
    /// redeclaration chain's representative): ADL added it.
    priv fn _outside(self, const cands: [*Decl], d: *Decl) -> bool {
        var *want? = NameLookup::representative(d)
        for var i: usize = 0; i < cands.size(); ++i {
            var *c  = (cands)[i]
            var *f? = dyn_cast<FunctionDecl>(c)
            if f != &null && f->where_lead != &null {
                c = unwrap!(f->where_lead)
            }

            if NameLookup::representative(c) == want {
                return false
            }
        }

        return true
    }

    priv fn _any_method(self, const cands: [*Decl]) -> bool {
        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((cands)[i])
            if f != &null && f->is_method() {
                return true
            }
        }

        return false
    }

    /// A call through a local initialized with a closure literal takes the
    /// closure's defaults for the trailing arguments it omits (closures.md,
    /// Default Parameters: "matching the behavior of regular functions").
    /// The `fn` TYPE carries no defaults, so they are read off the literal
    /// the local was built from, and appended as fresh copies: each node has
    /// one parent. Only literal defaults are copied (FIXME(CLOSURE-DEFAULTS):
    /// any other expression needs a clone or a thunk); otherwise the call is
    /// left short and the arity error stands, as it is when the variable can
    /// hold another function (_holds_init).
    priv fn _closure_defaults(self, n: *CallExpr, want: usize) {
        var c                    = self.dyn()->tu.strip_parens(n->callee)
        var id: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(c)
        if id == &null {
            return
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(id->resolved_decl)
        if vd == &null || vd->init == &null {
            return
        }

        var ce: *ClosureExpr? = dyn_cast_if_present<ClosureExpr>(
            self.dyn()->tu.strip_parens(vd->init),
        )

        if ce == &null || ce->params.size() != want || !self._holds_init(vd) {
            return
        }

        var have           = n->args.size()
        var extra: [*Expr]
        for var i: usize = have; i < want; ++i {
            var *p = ce->params[i]
            if is_null_addr(p) || p->default_val == &null {
                return
            }

            var *x? = self._copy_literal(p->default_val)
            if x == &null {
                return
            }

            extra.push(x)
        }

        var all = llvm::SmallVector<*Expr, 4>()
        for var i: usize = 0; i < have; ++i {
            all.push_back(n->args[i])
        }

        for var i: usize = 0; i < extra.size(); ++i {
            all.push_back(extra[i])
        }

        n->args.from_buf(all.data(), all.size(), self.dyn()->sc->ctx)
    }

    /// `vd` holds the value of its initializer wherever it is read: it is
    /// const, or nothing in the region it is visible in writes it
    /// (BindingWriteScan). That region is the enclosing function's body for
    /// a local, and the whole file for a script's top-level variable and for
    /// a local of the script's top-level code (a `static` local is visible
    /// only in its function, like any local). Any other variable with static
    /// storage may be written from another function or file, so it never
    /// qualifies unless const.
    priv fn _holds_init(self, vd: *VariableDecl) -> bool {
        if vd->is_const() {
            return true
        }

        var global = is_global_storage(vd) && vd->semantic_dc != &null
        if global && !script_top_var(self.dyn()->sc->script_root, vd) {
            return false
        }

        var scan                = BindingWriteScan(vd)
        var fd:  *FunctionDecl? = null
        if !global {
            var frames: *[TyperFrame] = &self.dyn()->frames
            for var k: usize = frames->size(); k > 0; --k {
                if (*frames)[k - 1].fn_decl != &null {
                    fd = (*frames)[k - 1].fn_decl
                    break
                }
            }
        }

        if fd == &null {
            scan.run(self.dyn()->sc->tu)
        } else if fd->body_block != &null {
            scan.dispatch_stmt(fd->body_block)
        } else if fd->body_expr != &null {
            scan.dispatch_expr(fd->body_expr)
        }

        return !scan.written
    }

    /// A fresh, untyped copy of the literal `e` (fresh_copy), or null for
    /// anything else. `e` stays in the closure's parameter list, so it is
    /// copied, never moved from: a move would empty its annotation list.
    priv fn _copy_literal(self, e: *Expr?) -> *Expr? {
        var ctx = self.dyn()->sc->ctx
        if isa_and_present<IntegerLiteralExpr>(e) {
            return cast<IntegerLiteralExpr>(unwrap!(e))->fresh_copy(ctx)
        } else if isa_and_present<FloatingLiteralExpr>(e) {
            return cast<FloatingLiteralExpr>(unwrap!(e))->fresh_copy(ctx)
        } else if isa_and_present<BooleanLiteralExpr>(e) {
            return cast<BooleanLiteralExpr>(unwrap!(e))->fresh_copy(ctx)
        } else if isa_and_present<CharacterLiteralExpr>(e) {
            return cast<CharacterLiteralExpr>(unwrap!(e))->fresh_copy(ctx)
        } else if isa_and_present<NullLiteralExpr>(e) {
            return cast<NullLiteralExpr>(unwrap!(e))->fresh_copy(ctx)
        } else if isa_and_present<StringLiteralExpr>(e) && !cast<StringLiteralExpr>(unwrap!(e))->is_format() {
            return cast<StringLiteralExpr>(unwrap!(e))->fresh_copy(ctx)
        }

        return &null
    }

    /// `[X]()`, `[unsafe *M::T](3)`: a list literal of one element that
    /// names a type (under any `unsafe`, prefix `*`, postfix `?`), then
    /// called. That is a vector type written as a constructor, which Kairo
    /// has no form for; left alone the element is SC094E with a `()` fix-it
    /// that gives `[X()]()`. Reported once at the call, the empty form
    /// rewritten to `[X]::with_capacity(0)`; with arguments no form says the
    /// same thing, so no fix-it.
    priv fn _called_vector_type(self, n: *CallExpr, callee: *Expr?) -> bool {
        var *ll? = dyn_cast_if_present<ListLiteralExpr>(callee)
        if ll == &null || ll->elements.size() != 1 || ll->repeat_count != &null {
            return false
        }

        var x: *Expr? = ll->elements[0]
        while x != &null {
            x = self.dyn()->tu.strip_parens(x)
            var *u? = dyn_cast_if_present<UnsafeExpr>(x)
            if u != &null {
                x = u->operand
                continue
            }

            var *un? = dyn_cast_if_present<UnaryOperatorExpr>(x)
            if un == &null {
                break
            }

            var k = un->op_token.kind
            if (un->is_prefix() && k == TokenKind::OpStar)
                || (un->is_postfix() && k == TokenKind::OpQuestion) {
                x = un->operand
                continue
            }

            break
        }

        if x == &null || x->is_poisoned() || self.dyn()->denoted_type(x) == &null {
            return false
        }

        var vt = self.dyn()->sc->ctx->get_spelling(ll->range)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC094E,
            n->range.start,
            f"'{vt}' is a vector type, not a constructor; an empty vector is '{vt}::with_capacity(0)'",
        )

        b.first(n->range, "a vector type called as a constructor")
        if n->args.size() == 0 {
            b.fix(
                SourceRange::from_bounds(ll->range.end, n->range.end),
                "::with_capacity(0)",
                f"make an empty '{vt}'",
            )
        }

        b.emit()
        self._type_args_blind(n)
        ll->poison()
        n->poison()
        return true
    }

    priv fn _type_args_blind(self, n: *CallExpr) {
        for var i: usize = 0; i < n->args.size(); ++i {
            self.dyn()->type_of(n->args[i], &null)
        }
    }

    /// The arguments of a call only the instance resolves (a member call
    /// through a `: type` parameter): typed as written, with no
    /// parameter to read a type from. A bare `&null` among them is the
    /// instance's too: it goes out as `nullptr`, which converts to whatever
    /// pointer the parameter clang picks takes, so it is left untyped
    /// (instantiation-dependent) rather than SC076E "cannot infer": the
    /// self-host mixins' `dyn()->type_of(e, &null)`.
    priv fn _type_args_dependent(self, n: *CallExpr) {
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            var nl: *NullLiteralExpr? = dyn_cast_if_present<NullLiteralExpr>(
                self.dyn()->tu.strip_parens(a),
            )

            if nl != &null && nl->is_ref {
                self.dyn()->mark_unknown(a)
                continue
            }

            var unsafe *at = self.dyn()->type_of(a, &null)
            // A nullable place proven non-null here goes out as its value
            // (Compiler/Spec/Nullables.md#narrowed-reads): no parameter is
            // known to say whether the value is needed, and without the
            // read a `*T?` reached C++ where the instance's parameter is a
            // `T*` (`self.dyn()->tu.decl_name(f)` after `if f == &null
            // { return }`). The value converts back implicitly
            // where the instance's parameter is the `T?` after all.
            if at != &null {
                self.dyn()->value_if_proven(a, at)
            }
        }
    }

    /// The explicit generic arguments of a call's callee name (`f<3>()`),
    /// for OverloadResolution to bind before deduction (Compiler/Spec/Eval.md#generic-value-parameters; the
    /// "explicit generic arguments are ignored" ticket). One that did not
    /// resolve leaves the list empty: the call deduces as it did before.
    /// A lane form's call: its arguments typed left to right against what
    /// the form and its type argument make them, then LaneOps' rules.
    priv fn _lane_form(self, n: *CallExpr, id: *NamedIdentExpr) -> *Type? {
        var lanes          = LaneOps(self.dyn()->sc, &self.dyn()->tu)
        var name           = self.dyn()->sc->ctx->get_spelling(id->name)
        var targs: [*Type]
        if !explicit_canon_args(&id->generic_args, &targs) {
            // A dependent type argument: the instance decides.
            for var i: usize = 0; i < n->args.size(); ++i {
                self.dyn()->type_of(n->args[i], &null)
            }

            self.dyn()->mark_unknown(n)
            return &null
        }

        var f:     LaneForm = lanes.form_of(n, id, name, &targs, n->args.size())
        var args:  [*Expr]
        var types: [*Type?]
        var bad             = false
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            // A shuffle's indices are each an integer of any type,
            // so the list has no element type to join them into; it stays
            // untyped, a carrier of its elements.
            var *ix? = if (f.ok
                           && f.kind == LaneFormKind::Shuffle
                           && i == 2) => (dyn_cast_if_present<ListLiteralExpr>(
                           strip_parens(a),
                       ))
                       else => &null
            if ix != &null {
                for var j: usize = 0; j < ix->elements.size(); ++j {
                    if self.dyn()->type_of(ix->elements[j], &null) == &null
                        || ix->elements[j]->is_poisoned() {
                        bad = true
                    }
                }

                args.push(a)
                types.push(&null)
                continue
            }

            var *want? = if (f.ok) => (lanes.form_expected(&f, i)) else => &null
            var at: *Type? = self.dyn()->type_of(a, want)
            if f.ok && f.kind == LaneFormKind::Splat && want != &null && at != &null {
                if !self.dyn()->check_convertible(a, want) {
                    bad = true
                }
            }

            if at == &null || a->is_poisoned() {
                bad = true
            }

            args.push(a)
            types.push(self.dyn()->tu.as_value(at))
        }

        if !f.ok || bad {
            self.dyn()->poison_only(n)
            return &null
        }

        // A dependent form is typed by its result column; its lane rules
        // wait for the instance.
        if lanes.form_waits(&f, types) {
            var *dr? = lanes.form_dependent_result(&f, types)
            if dr == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            n->value_category = Expr::ValueCategory::RValue
            return dr
        }

        var *r? = lanes.form_result(n, &f, args, types)
        if r == &null {
            self.dyn()->poison_only(n)
            return &null
        }

        n->value_category = Expr::ValueCategory::RValue
        return r
    }

    priv fn _set_explicit(self, gargs: *FrozenList<ChainType::GenericArg>) {
        var eargs: *[*Type] = &self.dyn()->ovl.explicit_args
        eargs->clear()
        if !explicit_canon_args(gargs, eargs) {
            eargs->clear()
        }

        for var i: usize = 0; i < eargs->size(); ++i {
            var a: *Type? = self.dyn()->sc->pack_argument(gargs->get(i)->ty)
            (*eargs)[i] = unwrap!(a)
        }
    }

    /// `y.foo(42)` selecting a STATIC requirement or a static extension
    /// member: rejected, with the fix-it to `T::foo(42)`. A requirement has no
    /// object to dispatch on, so a value names no witness; an extension
    /// member is a free function in the C++ it lowers to, so there is no
    /// receiver slot to drop the value into. Left alone, ExtensionLowering
    /// meets the call with nowhere to put it and ICEs. A plain class's static
    /// called through a value is C++'s rule and stays legal (it is a member
    /// of the class, and the value is discarded).
    priv fn _static_through_value(self,
                                  n:    *CallExpr,
                                  step: *ChainExpr::Step,
                                  f:    *FunctionDecl?,
                                  recv: *Type?) -> bool {
        if f == &null || f->is_method() || f->is_operator {
            return false
        }

        if step->access_kind == ChainExpr::AccessKind::ColonColon {
            return false
        }

        var *fd = unsafe (f as *Decl)
        var req = false
        if f->semantic_dc != &null {
            var *home? = (unwrap!(f->semantic_dc))->owner_decl()
            req = home != &null && isa_and_present<InterfaceDecl>(NameLookup::representative(home))
        }

        if !req && decl_extension_of(fd) == &null {
            return false
        }

        var nm   = self.dyn()->tu.decl_name(fd)
        var what = if (req) => ("static requirement") else => "static extension member"
        var ch: *ChainExpr? = dyn_cast_if_present<ChainExpr>(
            self.dyn()->tu.strip_parens(n->callee),
        )

        var at = if (step->name != &null) => (unwrap!(step->name)->range.start) else => step->range.start
        var b = self.dyn()->sc->diag->report(
            DiagID::SC247E,
            at,
            f"'{nm}' is a {what}; it takes no 'self' and is called through the type, not a value",
        )

        if step->name != &null {
            b.first(unwrap!(step->name)->range)
        } else {
            b.first(step->range)
        }

        if fd->range.is_valid() {
            b.note(
                DiagCode(DiagID::SC247N),
                fd->range.start,
                f"'{nm}' is declared here, without 'self'",
            )->child_first(fd->range)
        }

        // The receiver's TYPE as written in the diagnostics (`T`, not what a
        // bound T stands for): `T::foo` is the spelling that works in the
        // generic body the call is in.
        if ch != &null && recv != &null && step->name != &null {
            var ty: string = self.dyn()->tu.str(self.dyn()->tu.as_value(recv))
            b.fix(
                SourceRange(ch->range.start, unwrap!(step->name)->range.start),
                ty.copy() + "::",
                f"call it through the type: '{ty}::{nm}'",
            )
        }

        b.emit()
        return true
    }

    /// `A::begin(self)` in a class that derives its type parameter A: the
    /// method is found in A's bound, and the call names it through A, so
    /// each instance calls its own base's (the argument's override), not
    /// the bound's method. A itself, as the qualifier EmitIR spells; null
    /// for every other call. A static member is the bound's own, as it was
    /// resolved: an argument may redeclare one with another type.
    priv fn _param_base_qualifier(self, n: *CallExpr) -> *Type? {
        var ce: *ChainExpr? = dyn_cast<ChainExpr>(n->callee)
        if ce == &null || ce->steps.size() != 1 {
            return &null
        }

        var id: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(ce->base)
        if id == &null {
            return &null
        }

        var *gp? = dyn_cast_if_present<GenericParamDecl>(id->resolved_decl)
        if gp == &null || gp->owner == &null || gp->is_pack || gp->is_const_param {
            return &null
        }

        var *cd? = dyn_cast_if_present<ClassDecl>(gp->owner)
        if cd == &null {
            return &null
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var g: *GenericParamType? = self.dyn()->tu.param_edge(
                cd->derives_list.get(i),
            )

            if g != &null && g->param_index == gp->index {
                return g
            }
        }

        return &null
    }

    /// Resolve against `cands`, promote the winner onto `ident` or `step`.
    ///
    /// ### Parameters
    /// - `adl`: the callee was an unqualified name: widen `cands` with
    ///   argument-dependent lookup before resolving.
    priv fn _call_candidates(self,
                             n:            *CallExpr,
                             cands:        *[*Decl],
                             has_receiver: bool,
                             receiver:     *Type?,
                             const name:   string,
                             ident:        *NamedIdentExpr?,
                             step:         *ChainExpr::Step?,
                             adl:          bool = false) -> *Type? {
        var args: [ArgInfo]
        // THIS call's (_functor_call), taken before any argument's own call
        // is typed and could read it.
        var functor = self._functor_next
        self._functor_next = false
        // The type THIS call is expected to have, taken for the same reason.
        var ex: *Type? = self._call_expect
        self._call_expect = &null
        var alts: [*Type]
        self._take_alts(n, &alts)
        // The explicit arguments are THIS call's; typing an argument can be
        // a call of its own, and one that never sets them (a constructor
        // call, `make_box<Pair>(Pair(3, 4))`) read them as written on it:
        // "it takes 0 generic argument(s), and 1 were written".
        // The receiver's category likewise (ChainInfo::receiver_cat).
        // The receiver goes IN, not on afterwards: an interface member's
        // `Self` is the receiver, and viability is judged against it.
        var recv: *Type? = null
        if receiver != &null {
            // A member of `extend T?` takes the nullable itself as `self`
            //, and its extension's parameters deduce from it.
            recv = if (self.dyn()->cb.binds_nullable_member(step)) => (receiver)
                   else => self.dyn()->tu.strip_nullable(receiver)
            // `p.copy()` on a pointer (ChainBinding::binds_lang_copy) copies
            // the pointer: Self is the pointer type, not what it points at.
            // Through `->` the receiver is already the object, so
            // `pp->copy()` on a `**T` copies the `*T` it points at.
            var pt: *Type? = self.dyn()->tu.pointee(recv)
            var own_ptr = step != &null
                && (step->access_kind == ChainExpr::AccessKind::Dot
                    || step->access_kind == ChainExpr::AccessKind::Arrow)
                && self.dyn()->cb.binds_lang_copy(step)
            if pt != &null && !own_ptr {
                recv = pt
            }
        }

        var ok           = false
        var amb: [*Decl]
        {
            var _ctx = OvlCallScope(&self.dyn()->ovl)
            _ctx.own_call()
            self._type_call_args(
                n->args,
                *cands,
                has_receiver,
                recv,
                &null,
                ex,
                &amb,
            )

            ok = self.build_args(n->args, &args, cands)
        }

        if amb.size() > 1 {
            self._report_alt_ambiguity(n, name, &amb)
            return &null
        }

        self._callable_args(cands, &args, has_receiver)

        // ADL ([basic.lookup.argdep]): an unqualified call also sees functions
        // of the same name in the modules of its arguments' types: how
        // `swap(a, b)` on two `std::` values finds `std::swap` unqualified.
        // AFTER build_args, because it needs the argument types; an untyped
        // literal has none and associates nothing. Suppressed, as in C++,
        // when ordinary lookup found a method.
        var all: [*Decl]
        for var i: usize = 0; i < cands->size(); ++i {
            all.push((*cands)[i])
        }

        if adl && !self._any_method(*cands) {
            var scopes: [*DeclContext]
            for var i: usize = 0; i < args.size(); ++i {
                var arg_t: *Type? = args[i].ty
                if arg_t != &null {
                    self.dyn()->ml.associated_scopes(unwrap!(arg_t), &scopes)
                }
            }

            var imm = self.dyn()->sc->imm_table()->find_ident(name.copy())
            if scopes.size() > 0 && imm != u32::MAX {
                self.dyn()->ml.adl_candidates(
                    &scopes,
                    DeclName::ident(imm),
                    name.copy(),
                    cands,
                    &all,
                )
            }
        }

        for var i: usize = 0; i < all.size(); ++i {
            if decl_has_no_instance(all[i]) {
                self.dyn()->poison_only(n)
                return &null
            }
        }

        // `I::m(x, ...)`, the qualified form of a requirement call: the
        // qualifier is the interface, not the receiver. `self` is the first
        // argument, so Self is ITS type, and the requirement's `Self` reads
        // as that (through_receiver), as it would for `x.m(...)`.
        // The qualifier stays on the call (CallExpr::witness_iface, until
        // ExtensionLowering writes the declaring instance over it): a GENERIC
        // interface's arguments are on it and nowhere else, and resolution
        // binds the requirement's interface parameters from it.
        var qual: *Type? = null
        if !has_receiver
            && args.size() > 0
            && args[0].ty != &null
            && self._is_interface_type(recv) {
            qual             = canon_unqual(recv)
            n->witness_iface = qual
            recv             = self.dyn()->tu.as_value(args[0].ty)
            // Bare `Container::get(b, 0)` names no instance. Which one b
            // conforms to could be deduced from its declarations when only one
            // fits, but that is a second lookup to keep sound; the arguments
            // are one edit away.
            var *qr? = dyn_cast_if_present<RecordType>(qual)
            var qd: *Decl? = if (qr != &null) => (NameLookup::representative(
                                 self.dyn()->tu.pattern_of(qr->decl),
                             ))
                             else => &null
            if qd != &null
                && decl_generic_params(qd).size() > 0
                && self.dyn()->ded_scratch()->own_args(unwrap!(qr), qd) {
                var iname = self.dyn()->tu.decl_name(qd)
                var d = self.dyn()->sc->diag->report(
                    DiagID::SC248E,
                    n->range.start,
                    f"'{iname}' is generic, and a qualified call names its instance: write '{iname}<...>::{name}'",
                )

                d.first(n->range)
                d.note(unwrap!(qd)->range.start, named_declared_here(iname))->child_first(
                    qd->range,
                )

                d.emit()
                self.dyn()->poison_only(n)
                return &null
            }
        }

        var defer = qual == &null && self._callee_fixed(all, args, recv)
        if !self.narrow_args(
            &all,
            &args,
            has_receiver,
            recv,
            &null,
            &null,
            true,
            defer,
        ) {
            self.dyn()->poison_only(n)
            return &null
        }

        if ex == &null && alts.size() > 1 {
            ex = self._trial_call(
                n,
                &all,
                &args,
                has_receiver,
                recv,
                name,
                defer,
                qual,
                &alts,
            )
        }

        var r: OvlResult = self._resolve_with(
            n,
            &all,
            &args,
            has_receiver,
            recv,
            name,
            defer,
            qual,
            ex,
        )

        if r.outcome == OvlOutcome::Dependent || r.outcome == OvlOutcome::Deferred {
            self._check_forwarded_pack(n, all, args)
            self._note_written_void(ident, step, all)
            self.dyn()->flow.deferred_call(n, &all, has_receiver)
            // A range, list, set, map or tuple literal waited for its parameter
            // (range_literal_shape, list_literal_shape) and the instance
            // picks the callee. Where every candidate has one parameter at
            // its place and that parameter takes it (`sink(args..., 0..3)`
            // at `r: Range<usize>`, `sum(args..., [1, 2])` at `v: [usize]`),
            // it is typed with that parameter, as at a call resolved here;
            // otherwise it is its own type with nothing asking. Untyped here,
            // the literal reaches EmitIR with no lowering (I003E), and a
            // `Range<i32>` or `[i32; 2]` reaching a `Range<usize>` or
            // `[usize]` is no conversion at the instance.
            for var i: usize = 0; i < args.size(); ++i {
                if args[i].lit == LitKind::Range
                    || args[i].lit == LitKind::Tuple
                    || is_collection_lit(args[i].lit) {
                    var *want? = self._agreed_param_type(
                        all,
                        n->args,
                        i,
                        has_receiver,
                    )

                    if want != &null && !self.dyn()->ovl.literal_takes(&args[i], want, true) {
                        want = &null
                    }

                    self.dyn()->type_of(args[i].expr, want)
                }
            }

            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        if step != &null
            && self._static_through_value(
                unsafe (n as *CallExpr),
                unsafe (step as *ChainExpr::Step),
                r.decl,
                recv,
            ) {
            self.dyn()->poison_only(n)
            return &null
        }

        if recv != &null {
            r.ded.bind_from_record(canon_unqual(recv))
        }

        // defer-mode winner: its arguments are converted and checked as any
        // call's, but the call stays the instance's, no callee bound and no
        // type, so the backend still writes it as it did and a local
        // initialized from it is still typed by the instance
        if defer {
            self.finish_call_args(unwrap!(r.decl), &args, &r)
            n->inout_rivals = r.inout_rivals
            self._warn_unmarked(&args, &r)
            self.dyn()->mark_unknown(n)
            return &null
        }

        if step != &null && step->access_kind == ChainExpr::AccessKind::ColonColon {
            // an inherited static is named through the base that declares it,
            // which the path as written does not spell
            var *home? = Substitution(self.dyn()->sc).declaring_record(
                recv,
                r.decl,
            )

            n->qualifier = GenericArgs::instance_qualifier(
                r.decl,
                home,
                home != canon_unqual(recv),
            )

            if n->qualifier == &null && r.decl != &null && unwrap!(r.decl)->is_method() {
                n->qualifier = self._param_base_qualifier(n)
            }
        }

        // promote cell -> decl (hard invariant #7). A name N bound to ONE
        // decl is repointed too when the winner came from argument-dependent
        // lookup instead: EmitIR calls what the name is bound to, so `tag(b,
        // d)` with a Kairo `tag(b, x: bool)` in scope and C++'s `adl::tag`
        // winning called the Kairo one, converting the f64 to bool, a
        // conversion resolution had refused.
        if ident != &null && (ident->resolved_decl == &null || self._outside(*cands, unwrap!(r.decl))) {
            ident->resolved_decl  = r.decl
            ident->candidate_cell = &null
        }

        n->via_adl = adl && self._outside(*cands, unwrap!(r.decl))

        if step != &null && step->resolved_decl == &null {
            step->resolved_decl  = r.decl
            step->candidate_cell = &null
        }

        var winner: *Decl? = r.decl
        if functor {
            n->functor_op = r.decl
            self.dyn()->flow.operator_call(winner, n->callee, n->range)
        }

        self.finish_call_args(unwrap!(r.decl), &args, &r)
        if step != &null && r.receiver_bound {
            self.dyn()->flow.still_bound(n->callee)
        }

        n->inout_rivals = r.inout_rivals
        // A method taking a mutable `self` may write any field of its
        // receiver (Compiler/Spec/Nullables.md#weakening); a `const self` one cannot.
        if step != &null
            && r.receiver_bound
            && unwrap!(r.decl)->is_method()
            && !null_scan_const_method(r.decl) {
            var ce = dyn_cast_if_present<ChainExpr>(
                self.dyn()->tu.strip_parens(n->callee),
            )

            if ce != &null {
                self.dyn()->flow.mutable_self_call(ce, winner, n->range)
            }
        }

        if !self._check_constant_args(unwrap!(r.decl), &args, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        self._warn_unmarked(&args, &r)
        self._warn_unchecked_assumption(n, r.decl)
        self._write_arg_map(n, r.decl, args, &r)
        self.check_forwarded_bounds(n, r.decl, &r)
        if !self._reject_retired_alloc_fn(unsafe (n as *CallExpr), r.decl) {
            // its own error: the function is `prot`, and AccessCheck would
            // report the same call again
            self.dyn()->poison_only(n->callee)
            self.dyn()->poison_only(n)
            return &null
        }

        var *rt? = self.call_result_type(unwrap!(r.decl), &r)
        n->instance     = r.instance
        n->cxx_spec     = r.cxx_spec
        n->cxx_spec_set = r.cxx_spec_set
        var dargs = self.frozen_dep_args(&r)
        if dargs.size() > 0 {
            n->dep_args = dargs
        }

        // a callee whose inferred return failed leaves the call errored, a
        // dependent one leaves it unknown.
        if rt == &null {
            self.dyn()->mark_untyped_use(n, unwrap!(r.decl))
            return &null
        }

        return rt
    }

    /// A call the instance resolves names `void` among its written generic
    /// arguments: every candidate may be instantiated at it
    /// (InstantiationRegistry::void_uses). An extension member's list starts
    /// with the extension's parameters, which are never written.
    priv fn _note_written_void(self,
                               id:        *NamedIdentExpr?,
                               step:      *ChainExpr::Step?,
                               const all: [*Decl]) {
        var gl: *FrozenList<ChainType::GenericArg>? = &null
        if id != &null {
            gl = &id->generic_args
        } else if step != &null {
            gl = &step->generic_args
        }

        var written: [*Type]
        if gl == &null || gl->size() == 0 || !explicit_canon_args(unwrap!(gl), &written) {
            return
        }

        var reg: *InstantiationRegistry? = self.dyn()->sc->instances
        for var i: usize = 0; reg != &null && i < all.size(); ++i {
            var *ext? = decl_extension_of(all[i])
            var first = if (ext != &null) => (decl_generic_params(unwrap!(ext)).size()) else => (0 as usize)
            reg->note_void_args(all[i], written, first)
        }
    }

    /// A call with an argument only the instance types (ArgInfo::dependent)
    /// whose callee that argument cannot change: every candidate is a Kairo
    /// function with no generic parameters of its own or of its extension,
    /// reached through no receiver or a record one. No argument type then
    /// deduces, adds an ADL candidate at the instance (the backend names the
    /// callee qualified) or picks among imported templates, so the call
    /// resolves in defer mode: the untyped arguments are assumed, every
    /// other argument is converted and checked against its parameter, and
    /// only a lone viable candidate is chosen (OverloadResolution::_undecided).
    /// An argument naming an overload set or generic function is untyped for
    /// another reason (_callable_args) and keeps the whole call per instance.
    priv fn _callee_fixed(self, const all: [*Decl], const args: [ArgInfo], recv: *Type?) -> bool {
        var any = false
        for var i: usize = 0; i < args.size(); ++i {
            // `args...` stands for any number of arguments, so the arity is the instance's
            if isa_and_present<PackExpansionExpr>(
                self.dyn()->tu.strip_parens(args[i].expr),
            ) {
                return false
            }

            if !args[i].dependent {
                continue
            }

            if self.dyn()->names_callable(args[i].expr) {
                return false
            }

            any = true
        }

        if !any || all.size() == 0 {
            return false
        }

        if recv != &null && self.dyn()->tu.record_decl(canon_unqual(recv)) == &null {
            return false
        }

        for var i: usize = 0; i < all.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>((all)[i])
            if f == &null || f->is_imported() || f->generic_params.size() > 0 {
                return false
            }

            var *ext? = decl_extension_of(f)
            if ext != &null && decl_generic_params(ext).size() > 0 {
                return false
            }
        }

        return true
    }

    /// Nullable places passed where only their VALUE fits (Compiler/Spec/Nullables.md#narrowed-reads).
    /// Selection judges an argument by ArgInfo::ty, which for a `T?` place
    /// is `T?`, so `take(a)` with `fn take(x: i32)` would be "no matching
    /// overload" even after `if a?`. Only when no candidate takes the
    /// arguments as they are, and one does with the nullable places read as
    /// their values, are those reads made: each one narrowed when its place
    /// is proven non-null, else the nullness error (false: reported). A
    /// read some candidate does not need: one still viable with that
    /// argument left nullable is left alone, so a `T?` parameter keeps
    /// its nullable and is never asked about. A `T?` overload, or a call
    /// that type-checks as written, is untouched.
    ///
    /// The resolution of a call, a method, a constructor, a subscript's
    /// `op []` / `op []=` and an infix user operator other than equality,
    /// `===` and `??` goes through it. `frees` / `fargs` are a mixed
    /// resolution's free candidates and their arguments, `fargs[i + 1]`
    /// being `args[i]` (the receiver operand first); a read made is made in
    /// both. `must` false narrows a proven place and reports nothing: the
    /// check that `cands` are only some of the forms that may take the
    /// arguments makes, before the one that resolves. `defer`: the call
    /// resolves in defer mode (_callee_fixed), and is judged so here.
    fn narrow_args(self,
                   cands:        *[*Decl],
                   args:         *[ArgInfo],
                   has_receiver: bool,
                   recv:         *Type?,
                   frees:        unsafe *[*Decl] = &null,
                   fargs:        unsafe *[ArgInfo] = &null,
                   must:         bool = true,
                   defer:        bool = false) -> bool {
        var idx: [usize]
        for var i: usize = 0; i < args->size(); ++i {
            var *a = &(*args)[i]
            if a->expr == &null || a->marked || a->ty == &null {
                continue
            }

            if self.dyn()->flow.narrowed_type(a->ty) == &null {
                continue
            }

            idx.push(i)
        }

        if idx.size() == 0 {
            return true
        }

        // Judged as the call will be (OverloadResolution::call_syntax).
        var ok_as_is = false
        {
            var _ctx = OvlCallScope(&self.dyn()->ovl)
            self.dyn()->ovl.call_syntax = true
            ok_as_is = self.dyn()->ovl.any_viable(
                cands,
                args,
                has_receiver,
                frees,
                fargs,
                recv,
                defer,
            )
        }

        if ok_as_is {
            return true
        }

        var alt             = copy_args(*args)
        var falt: [ArgInfo]
        if fargs != &null {
            falt = copy_args(*fargs)
        }

        var fp: unsafe *[ArgInfo] = &null
        if fargs != &null {
            fp = unsafe &falt
        }

        for var j: usize = 0; j < idx.size(); ++j {
            alt[idx[j]].ty = self.dyn()->flow.narrowed_type(alt[idx[j]].ty)
            if fargs != &null {
                falt[idx[j] + 1].ty = alt[idx[j]].ty
            }
        }

        // No candidate takes the arguments either way: some other argument
        // is wrong. A proven place a candidate is rejected at as written,
        // and at which none is once it is read as its value, is read so all
        // the same, so the candidate notes name the argument that is wrong
        // and not a nullable the flow already narrowed. Any other place is
        // left as it is, its note too. Only when `cands` is the whole set
        // (`must`): a partial set taking nothing says nothing about the call.
        if !self.dyn()->ovl.any_viable(
            cands,
            &alt,
            has_receiver,
            frees,
            fp,
            recv,
            defer,
        ) {
            if must {
                var was: [bool] = self.dyn()->ovl.blamed_args(
                    cands,
                    args,
                    has_receiver,
                    frees,
                    fargs,
                    recv,
                    defer,
                )

                var now: [bool] = self.dyn()->ovl.blamed_args(
                    cands,
                    &alt,
                    has_receiver,
                    frees,
                    fp,
                    recv,
                    defer,
                )

                var read: [usize]
                for var j: usize = 0; j < idx.size(); ++j {
                    if was[idx[j]] && !now[idx[j]] {
                        read.push(idx[j])
                    }
                }

                self._read_args(args, fargs, &read, false)
            }

            return true
        }

        // Keep only the reads some viable candidate needs.
        var need: [usize]
        for var j: usize = 0; j < idx.size(); ++j {
            var *keep? = alt[idx[j]].ty
            alt[idx[j]].ty = (*args)[idx[j]].ty
            if fargs != &null {
                falt[idx[j] + 1].ty = alt[idx[j]].ty
            }

            var still = self.dyn()->ovl.any_viable(
                cands,
                &alt,
                has_receiver,
                frees,
                fp,
                recv,
                defer,
            )

            if still {
                continue
            }

            alt[idx[j]].ty = keep
            if fargs != &null {
                falt[idx[j] + 1].ty = keep
            }

            need.push(idx[j])
        }

        return self._read_args(args, fargs, &need, must)
    }

    /// Read the nullable places `which` of `args` as their values
    /// (NullnessFlow::read_value): a proven one is narrowed, in `fargs` too
    /// (`fargs[i + 1]` is `args[i]`); an unproven one is the nullness
    /// error when `must`, else left as it is. False when one was reported.
    priv fn _read_args(self,
                       args:  *[ArgInfo],
                       fargs: unsafe *[ArgInfo],
                       which: *[usize],
                       must:  bool) -> bool {
        var ok = true
        for var j: usize = 0; j < which->size(); ++j {
            var k: usize = (*which)[j]
            var *a       = &(*args)[k]
            var o        = self.dyn()->flow.read_value(a->expr, must)
            if o == NULL_READ_REFUSED {
                ok = false
                continue
            }

            if o == NULL_READ_NARROWED {
                a->ty = unwrap!(a->expr)->type_
                if fargs != &null {
                    (*fargs)[k + 1].ty = a->ty
                }
            }
        }

        return ok
    }

    /// A clang builtin's `I` positions take an integer constant. Checked
    /// here, at the Kairo argument: left to clang, the error lands on the
    /// emitted token stream, where the user wrote nothing.
    ///
    /// A constant is an integer, bool or char literal, a `sizeof` or
    /// `alignof`, either under unary `-`, `+`, `~`, `!`, combined by integer
    /// arithmetic (`8 * alignof T`), or cast `as` an
    /// integer or bool type: all of these are ICEs to clang, and a sizeof /
    /// alignof of a dependent type is a value-dependent one it folds at
    /// instantiation. Nothing else is yet: the evaluator is a stub, so an
    /// `eval` binding has no value sema can read, and accepting one here would
    /// only move the error back into clang.
    priv fn _check_constant_args(self, f: *FunctionDecl, args: *[ArgInfo], r: *OvlResult) -> bool {
        if f->ffi_ice_mask == 0 {
            return true
        }

        var ok = true
        for var i: usize = 0; i < args->size(); ++i {
            var pi = if (i < r->arg_to_param.size()) => (r->arg_to_param[i]) else => ARG_PACK_TAIL
            if pi >= 32 { // pack tail / C `...`: no mask bit.
                continue
            }

            if (f->ffi_ice_mask & (1 as u32) << (pi as u32)) == 0 {
                continue
            }

            var *a = &(*args)[i]
            if self._is_constant_arg(a->expr) {
                continue
            }

            self.dyn()->fail(
                a->expr,
                DiagID::SC108E,
                f"argument {pi + 1} of '{self.dyn()->tu.decl_name((unsafe (f as *Decl)))}' must be an integer constant",
            )

            ok = false
        }

        return ok
    }

    priv fn _is_constant_arg(self, e_in: *Expr?) -> bool {
        var e: *Expr? = self.dyn()->tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        if isa_and_present<UnaryOperatorExpr>(e) {
            var *u = cast_present<UnaryOperatorExpr>(e)
            var k  = u->op_token.kind
            if k == TokenKind::OpMinus
                || k == TokenKind::OpPlus
                || k == TokenKind::OpTilde
                || k == TokenKind::OpExclaim {
                return self._is_constant_arg(u->operand)
            }

            return false
        }

        if isa_and_present<BinaryOperatorExpr>(e) {
            // `8 * alignof T`: integer arithmetic of constants is an ICE (a
            // dependent one folds at instantiation). Comparisons and
            // logical operators are left out, a bool result is not wanted here.
            var *b = cast_present<BinaryOperatorExpr>(e)
            var k  = b->op_token.kind
            if k != TokenKind::OpPlus
                && k != TokenKind::OpMinus
                && k != TokenKind::OpStar
                && k != TokenKind::OpSlash
                && k != TokenKind::OpPercent
                && k != TokenKind::OpAmp
                && k != TokenKind::OpPipe
                && k != TokenKind::OpCaret
                && k != TokenKind::OpLessLess
                && k != TokenKind::OpGreaterGreater {
                return false
            }

            return self._is_constant_arg(b->lhs) && self._is_constant_arg(b->rhs)
        }

        if isa_and_present<TypeCastExpr>(e) {
            // `alignof(T) as i32`: a cast keeps an ICE an ICE only when it
            // lands on an integer (or bool); `as f64` does not.
            var *c = cast_present<TypeCastExpr>(e)
            if is_null_addr(c->target) || c->target->canonical == &null {
                return false
            }

            var *tt? = c->target->canonical
            if !self.dyn()->tu.is_integer(tt) && !self.dyn()->tu.is_bool(tt) {
                return false
            }

            return self._is_constant_arg(c->operand)
        }

        if isa<SizeOfExpr>(e) || isa<AlignOfExpr>(e) || isa<TypeTraitExpr>(e) {
            return true
        }

        // Not literal_shape: that is the overload ranker's view, which takes
        // floats and `null` (not constants here) and refuses a bool, the
        // very literal `__builtin_coro_promise`'s third slot wants.
        return isa<IntegerLiteralExpr>(e)
            || isa_and_present<BooleanLiteralExpr>(e)
            || isa_and_present<CharacterLiteralExpr>(e)
    }

    /// `CallExpr::arg_map`, written once, at Selected. Parallel to the CALLEE'S
    /// PARAMETERS with `self` in slot 0, holding the index into `args` of the
    /// argument bound to each parameter, -1 for "use the default", and for the
    /// pack the index of its first argument with `pack_len` beside it.
    ///
    /// The resolver's own `arg_to_param` is the other direction and over a
    /// receiver-EXCLUDED view, so it cannot be handed to CallLowering as-is:
    /// inverting it here means nothing downstream re-derives the mapping.
    priv fn _write_arg_map(self,
                           n:          *CallExpr?,
                           f:          *FunctionDecl?,
                           const args: [ArgInfo],
                           r:          *OvlResult) {
        if n == &null || f == &null {
            return
        }

        var np                             = f->params.size()
        var map: llvm::SmallVector<i32, 8>
        for var i: usize = 0; i < np; ++i {
            map.push_back(-1)
        }

        // view index -> f->params index. finish_call_args builds the same view
        // for the same reason; the offset is the receiver the resolver skipped.
        var off: usize = 0
        if np > 0 && !is_null_addr(f->params[0]) && f->params[0]->is_self && r->receiver_bound {
            off = 1
        }

        // The receiver bound to `self` is no argument: -2, not -1, which reads
        // as "use the default" and would send CallLowering looking for one.
        if off == 1 {
            map[0] = -2
        }

        var pack_lo: i32   = -1
        var pack_n:  usize = 0
        var pack_at        = usize::MAX
        for var i: usize = 0; i < np; ++i {
            if !is_null_addr(f->params[i]) && f->params[i]->is_pack {
                pack_at = i
                break
            }
        }

        for var i: usize = 0; i < args.size(); ++i {
            var pi = if (i < r->arg_to_param.size()) => (r->arg_to_param[i]) else => ARG_PACK_TAIL
            if pi == ARG_C_VARARG {
                continue
            }

            if pi == ARG_PACK_TAIL {
                // Pack tail. Its run is contiguous (SC022E rejects otherwise),
                // so the first index and the count describe it exactly.
                if pack_lo == (-1 as i32) {
                    pack_lo = (i as i32)
                }

                pack_n += 1
                continue
            }

            var slot = pi + off
            if slot < np {
                map[slot] = (i as i32)
            }
        }

        if pack_at != usize::MAX && pack_lo != (-1 as i32) {
            map[pack_at] = pack_lo
        }

        n->arg_map.from_buf(map.data(), map.size(), self.dyn()->sc->ctx)
        n->pack_len   = (pack_n as u32)
        n->pack_elems = self._frozen_types(r->pack_elems)
    }

    /// An object of an abstract class, one with a pure virtual method
    /// (a bodyless `virtual fn`) that it and its bases leave unoverridden,
    /// cannot be made: `A()`, `A{ ... }`. Said here, at the construction,
    /// with a note at the method that keeps it abstract; left to clang it
    /// is CL001E "allocating an object of abstract class type" pointing into
    /// the generated C++. A pointer or reference to one is fine. Reports,
    /// poisons `n` and returns true when `d` is abstract.
    fn reject_abstract(self, n: *Expr, d: *Decl, of: *Type? = null) -> bool {
        var pure: *FunctionDecl? = self.dyn()->tu.first_pure_left(d, of)
        if pure == &null {
            return false
        }

        var cname: string = self.dyn()->tu.decl_name(d)
        var pure_         = unwrap!(pure)

        var mname               = self.dyn()->tu.decl_name(pure_)
        var odc:  *DeclContext? = pure_->semantic_dc
        var *od? = if (odc != &null) => (odc->owner_decl()) else => &null
        var owner = if (od != &null) => (self.dyn()->tu.decl_name(od)) else => cname.copy()
        var b = self.dyn()->sc->diag->report(
            DiagID::SC249E,
            n->range.start,
            f"cannot create an object of abstract class '{cname}'",
        )

        b.first(n->range)
        var why = f"'{owner}::{mname}' is pure virtual and '{cname}' does not override it"
        if owner == cname {
            why = f"'{mname}' is pure virtual: a 'virtual fn' with no body"
        }

        b.note(DiagCode(DiagID::SC249N), pure_->range.start, why.copy())->child_first(
            pure->range,
        )

        b.emit()
        n->poison()
        return true
    }

    /// `Foo(args)` on a record type: constructors live in the type's own
    /// table under DeclName::ctor(). No ctor + no args is the default ctor.
    ///
    /// A DEPENDENT record that can be named (`Box<T>(p)` in a generic
    /// body) is typed with that record, exactly as ControlTyping's
    /// _init_fields types `Box<T>{ ... }`: codegen ICEs on an untyped
    /// constructor call, and the type is right there to name. Its pattern's
    /// constructors are resolved in defer mode (resolve_deferred): a
    /// parameter still dependent through the record's arguments is assumed
    /// viable, a concrete one ranks and errors as in any call. A winner is
    /// written exactly as for a concrete call; a tie only the instance can
    /// break leaves ctor_decl null, and the emitted `Box<T>(args)` lets
    /// clang pick per instance (Compiler/Spec/Generics.md#member-types-of-a-generic-instance). Only a head with no
    /// record to name: an unbounded `T::Inner` stays unknown.
    /// `d` is a type alias whose body Sema cannot resolve until an instance
    /// fixes a generic parameter (the alias names a member of a `: type`
    /// parameter): a sema gap that is not an error.
    priv fn _dependent_alias(self, d: *Decl?) -> bool {
        var *td? = dyn_cast_if_present<TypeAliasDecl>(d)
        if td == &null || td->aliased == &null {
            return false
        }

        return unwrap!(td->aliased)->is_dependent() && unwrap!(td->aliased)->canonical == &null
    }

    /// `inferred`: `rec` is what _construction_type gave. Asked again, an
    /// alias head (`B3(x)` in `fn <X>`) would read the dependent Box<X> as a
    /// seed with nothing left to deduce the alias's T from.
    priv fn _ctor_call(self, n: *CallExpr, rec: *Type?, inferred: bool = false) -> *Type? {
        // The type THIS construction is expected to have: taken before any
        // argument is typed (an argument's own call sets its own).
        var ex: *Type? = self._call_expect
        self._call_expect = &null
        // `T::Node(args)`: only a constructor the associated type's bounds
        // promise (see ControlTyping::_assoc_init).
        if isa_and_present<AssocType>(canon_unqual(rec)) {
            return self._assoc_ctor_call(n, unwrap!(rec))
        }

        var d:  *Decl? = self.dyn()->tu.record_decl(rec)
        var dep        = unwrap!(rec)->is_dependent()
        if d == &null && dep {
            self.dyn()->mark_unknown(n)
            self._type_args_blind(n)
            return &null
        }

        if d == &null {
            // an alias of a builtin, `i32(x)` style: not a call.
            self.dyn()->fail(
                n,
                DiagID::SC037E,
                f"'{self.dyn()->tu.str(rec)}' is not constructible with a call; use 'as'",
            )

            return &null
        }

        var built: *Type? = if (inferred) => (rec) else => self._construction_type(n, unwrap!(rec), ex)
        if built == &null {
            return &null
        }

        if built != rec {
            return self._ctor_call(n, built, true)
        }

        if !dep && self.reject_abstract(n, d, rec) {
            self._type_args_blind(n)
            return &null
        }

        // Before the constructor is chosen: a dependent argument may leave
        // that choice to the instance, and an implicit constructor has
        // none to choose.
        if dep && !self.check_record_bounds(n->range, rec) {
            self._type_args_blind(n)
            self.dyn()->poison_only(n)
            return &null
        }

        // A C++ instance's constructors are clang's, read off its filled
        // table: unfilled, the pattern's stand in, every parameter spelled in
        // the template's own dependent names. `unique_ptr<Compilation>(raw)`
        // as an instance's first use then offered `explicit unique_ptr(
        // pointer)` with `pointer` '<ffi type>', and no raw pointer converted
        // (SC063E). Member lookup and `::` fill on demand; a
        // constructor call is the same demand.
        if !dep {
            MemberLookup::ensure_filled(self.dyn()->sc, d)
        }

        var body = self.dyn()->sc->record_body(rec) // an unfilled instance has an empty table; its body's (a selected partial's).
        if body == &null {
            body = self.dyn()->tu.pattern_of(d)
        }

        var cands: [*Decl]
        self._ctors_of(body, &cands)
        if cands.size() == 0 {
            if n->args.size() == 0 {
                // The implicit default constructor, which exists only when
                // every base and field can be built from nothing: the one
                // answer `var x: R` gets too. A field with no value to
                // assume stays unset, and MoveCheck refuses its first read,
                // or the call itself where the value is used at once.
                // InitCheck asks again once every enum's values are known.
                if !dep && Substitution(self.dyn()->sc).reject_default_call(n, rec) {
                    return &null
                }

                return rec
            }

            self._type_args_blind(n)
            self.dyn()->sc->diag->report(
                DiagID::SC038E,
                n->range.start,
                f"'{self.dyn()->tu.decl_name(d)}' declares no constructor taking arguments",
            ).first(n->range)->note(unwrap!(d)->range.start, type_declared_here())->child_first(
                d->range,
            )->emit()
            n->poison()
            return &null
        }

        // An argument that is a call takes the type its parameter has, as at
        // a call of a function (_type_call_args).
        var amb: [*Decl]
        if !dep && !decl_is_imported(d) {
            self._type_call_args(n->args, cands, true, rec, &null, &null, &amb)
        }

        if amb.size() > 1 {
            self._report_alt_ambiguity(n, self.dyn()->tu.decl_name(d), &amb)
            return &null
        }

        var args: [ArgInfo]
        var ok              = self.build_args(n->args, &args)
        if !dep && !self.narrow_args(&cands, &args, true, rec) {
            self.dyn()->poison_only(n)
            return &null
        }

        var r = OvlResult()
        if dep {
            var _ctx = OvlCallScope(&self.dyn()->ovl)
            self.dyn()->ovl.call_expr     = n
            self.dyn()->ovl.bounds_decide = self.dyn()->bounds_decide()
            r = self.dyn()->ovl.resolve_deferred(
                &cands,
                &args,
                true,
                n->range,
                self.dyn()->tu.decl_name(d),
                unwrap!(rec),
            )
        } else {
            var _ctx = OvlCallScope(&self.dyn()->ovl)
            self.dyn()->ovl.call_syntax = true
            self.dyn()->ovl.call_expr   = n
            r = self.dyn()->ovl.resolve(
                &cands,
                &args,
                true,
                n->range,
                self.dyn()->tu.decl_name(d),
                rec,
            )
        }

        // An argument only the instance types, `Sink(args...)`, a pack
        // expansion, leaves the constructor undecided, but not the type:
        // a constructor call is its record whichever one wins. Typed as
        // Deferred is, ctor_decl null, and clang picks per instance from
        // the emitted `Sink(args...)`. Left unknown, codegen would ICE on
        // the untyped constructor call; a function call has no such need.
        if r.outcome == OvlOutcome::Dependent || r.outcome == OvlOutcome::Deferred {
            if !ok {
                self.dyn()->poison_only(n)
                return &null
            }

            self._finish_args_unselected(args)
            self.dyn()->flow.deferred_call(n, &cands, true)
            n->value_category = Expr::ValueCategory::RValue
            return rec
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        if !ok {
            self.dyn()->poison_only(n)
            return &null
        }

        r.ded.bind_from_record(rec)
        self.finish_call_args(unwrap!(r.decl), &args, &r)
        n->inout_rivals = r.inout_rivals
        self._warn_unmarked(&args, &r)
        self._write_arg_map(n, r.decl, args, &r)
        // A generic constructor's bounds bind the caller's parameters as a
        // generic function's do: `Box(a)` with `a: T` needs T's bounds to
        // grant them.
        if !self.check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        n->ctor_decl = r.decl
        if dep {
            n->value_category = Expr::ValueCategory::RValue
        } else if !unwrap!(r.decl)->is_imported() {
            // A generic constructor's instance, registered as a generic
            // function's is: ConformanceChecking checks its `impl` bounds
            // at this call through `n->instance`.
            self.call_result_type(unwrap!(r.decl), &r)
            n->instance = r.instance
        }

        return rec
    }

    /// The constructors declared in record body `body`, appended to `out`.
    priv fn _ctors_of(self, body: *Decl?, @inout out: [*Decl]) {
        var dc: *DeclContext? = NameLookup::context_of(body)
        if dc == &null {
            return
        }

        var scope: *DeclContext = dc
        var cell: SemaLookupResult = self.dyn()->sc->lookup.in_context(
            scope,
            DeclName::ctor(),
        )

        if cell.found() {
            var ocell: *OverloadCell = unwrap!(cell.cell)
            for var i: usize = 0; i < ocell->size(); ++i {
                var cand: *Decl? = ocell->get(i)
                out.push(unwrap!(cand))
            }
        }
    }

    /// The record construction `n` makes, its callee denoting `rec`: `rec`
    /// itself, or the instance it infers when its callee names a generic
    /// record or alias with no list or a short one (construction_seed).
    /// Null, `n` poisoned, when nothing is inferred.
    priv fn _construction_type(self, n: *CallExpr, rec_in: *Type, expected: *Type?) -> *Type? {
        var *rec          = rec_in
        var owner: *Decl? = null
        var gargs         = FrozenList<ChainType::GenericArg>()
        if !self.construction_seed(n->callee, &rec, &owner, &gargs) {
            return rec
        }

        return self._infer_record(n, rec, unwrap!(owner), gargs, expected)
    }

    /// Whether `rec`, what construction head `head` denotes, is a seed: a
    /// generic Kairo record written with its arguments left to infer from
    /// the construction (CLASSINFER). `Box` with no list, `P<i64>` short of
    /// `class <T, U> P`, `Outer<i32>::Gin` through an instance, an alias of
    /// one of them (`B3` of `type <T> B3 = Box<T>`, whose body is the
    /// seed). `owner` is set to the declaration whose parameters are
    /// inferred, the record or the alias; `gargs` to the list written on
    /// the head. A bare name in a body of the record's own, with no
    /// instance before it, is the current instance there, as on a path
    /// (GenericArgs::own_instance), and no seed: `rec` is set to it, which
    /// in an `extend` is over the block's parameters and not the class's.
    /// An imported class template with nothing written is left to C++ where
    /// more than its constructors decides (_cxx_deduces).
    fn construction_seed(self,
                         head:  *Expr?,
                         rec:   *(*Type),
                         owner: *(*Decl?),
                         gargs: *FrozenList<ChainType::GenericArg>) -> bool {
        var rt: *RecordType? = dyn_cast_if_present<RecordType>(
            canon_unqual(*rec),
        )

        if rt == &null || head == &null {
            return false
        }

        var rep: *Decl? = NameLookup::representative(rt->decl)
        if !GenericArgs::is_record_decl(rep) || decl_generic_params(rep).size() == 0 {
            return false
        }

        var e:     *Expr?           = self.dyn()->tu.strip_parens(head)
        var id:    *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(e)
        var ce:    *ChainExpr?      = dyn_cast_if_present<ChainExpr>(e)
        var hd:    *Decl?           = null
        var listed                  = false
        if id != &null {
            hd     = id->resolved_decl
            *gargs = id->generic_args
            listed = id->has_arg_list()
        } else if ce != &null && ce->steps.size() > 0 {
            var *st = ce->steps.get(ce->steps.size() - 1)
            hd     = st->resolved_decl
            *gargs = st->generic_args
            listed = st->has_arg_list()
        }

        var hrep: *Decl? = NameLookup::representative(hd)
        if hrep == &null || listed && !GenericArgs::leaves_required(hrep, gargs->size()) {
            return false
        }

        if !listed && self._cxx_deduces(unwrap!(rep)) {
            return false
        }

        var ta: *TypeAliasDecl? = dyn_cast_if_present<TypeAliasDecl>(hrep)
        if ta != &null {
            if ta->is_associated || ta->generic_params.size() == 0 {
                return false
            }

            *owner = hrep
            return true
        }

        if hrep != rep || !self._leaves_own(rt, rep) {
            return false
        }

        if !listed && rt->outer == &null {
            var own: *Type? = self.dyn()->own_instance(rep, *gargs, unwrap!(e), unwrap!(e)->range)
            if own != &null {
                *rec = unwrap!(own)
                return false
            }
        }

        *owner = hrep
        return true
    }

    /// An argument of record `t` is still `rep`'s own parameter there.
    priv fn _leaves_own(self, t: *Type, rep: *Decl?) -> bool {
        var rt: *RecordType? = dyn_cast_if_present<RecordType>(canon_unqual(t))
        for var i: usize = 0; rt != &null && i < rt->args.size(); ++i {
            if GenericArgs::is_own_param(rt->args[i], rep, i) {
                return true
            }
        }

        return false
    }

    /// C++ deduces a construction of class template `rep` from more than its
    /// constructors' own parameters: a deduction guide, or a constructor
    /// template, whose constraints only clang evaluates. Such a construction
    /// keeps the template's pattern as its type.
    priv fn _cxx_deduces(self, rep: *Decl) -> bool {
        if !decl_is_imported(rep) {
            return false
        }

        var ctors: [*Decl]
        self._ctors_of(rep, &ctors)
        for var i: usize = 0; i < ctors.size(); ++i {
            if decl_generic_params(ctors[i]).size() > 0 {
                return true
            }
        }

        return ForeignInstantiate::has_deduction_guide(rep)
    }

    /// `Box(4)` for `class <T> Box { fn Box(self, v: T) }` is `Box<i32>(4)`,
    /// and `Box(u)` in `fn <U>` is `Box<U>(u)`: seed `seed`'s open
    /// arguments are inferred by the rule a generic function call has
    /// (OverloadResolution::infer_construction), the primary's
    /// constructors the candidates ([over.match.class.deduct]: a partial
    /// specialization's take no part). With no constructor declared, or an
    /// argument only an instance types, the head reads as if its list were
    /// complete (listed_construction).
    priv fn _infer_record(self,
                          n:        *CallExpr,
                          seed:     *Type,
                          owner:    *Decl,
                          gargs:    FrozenList<ChainType::GenericArg>,
                          expected: *Type?) -> *Type? {
        var alts: [*Type]
        self._take_alts(n, &alts)
        var rep: *Decl? = NameLookup::representative(
            self.dyn()->tu.record_decl(seed),
        )

        var cands: [*Decl]
        self._ctors_of(rep, &cands)
        if cands.size() == 0 || gargs.size() > 0 && self._cxx_deduces(unwrap!(rep)) {
            return self.listed_construction(
                n,
                n->callee->range,
                seed,
                owner,
                gargs,
            )
        }

        // `Box(Box(6))` at a `Box<Box<i64>>`: the seed, matched against the
        // expected type, says what an argument that is a call is expected to be.
        var cxx          = decl_is_imported(rep)
        var amb: [*Decl]
        if !cxx {
            self._type_call_args(
                n->args,
                cands,
                true,
                &null,
                seed,
                expected,
                &amb,
            )
        }

        if amb.size() > 1 {
            self._report_alt_ambiguity(n, self.dyn()->tu.decl_name(owner), &amb)
            return &null
        }

        var args: [ArgInfo]
        if !self.build_args(n->args, &args) {
            self.dyn()->poison_only(n)
            return &null
        }

        // [over.match.class.deduct]: a C++ template's one argument of its own
        // type is copied, `Wrap(w)` is w's type
        if cxx && gargs.size() == 0 && args.size() == 1 {
            var at: *Type? = canon_unqual(self.dyn()->tu.as_value(args[0].ty))
            var ad: *Decl? = self.dyn()->tu.record_decl(at)
            if ad != &null && NameLookup::representative(self.dyn()->tu.pattern_of(ad)) == rep {
                return at
            }
        }

        // what Kairo cannot read of a C++ constructor is clang's to report
        if cxx {
            self.dyn()->sc->diag->push_suppress()
        }

        var _ctx = OvlCallScope(&self.dyn()->ovl)
        self.dyn()->ovl.call_syntax = true
        self.dyn()->ovl.call_expr   = n
        var ex: *Type? = expected
        if ex == &null && alts.size() > 1 && !cxx {
            ex = self._trial_ctor(&cands, &args, seed, owner, n, &alts)
        }

        var listed = false
        var t: *Type? = self.dyn()->ovl.infer_construction(
            &cands,
            &args,
            seed,
            owner,
            n->range,
            self.dyn()->tu.decl_name(owner),
            &listed,
            ex,
        )

        if cxx {
            self.dyn()->sc->diag->pop_suppress()
            listed = t == &null || self._leaves_own(unwrap!(t), rep)
        }

        if listed {
            return self.listed_construction(
                n,
                n->callee->range,
                seed,
                owner,
                gargs,
            )
        }

        if t == &null {
            self.dyn()->poison_only(n)
        } else if ex != &null && !cxx && self._literal_overflows(&cands, &args, n->args, unwrap!(t)) {
            self.dyn()->poison_only(n)
            return &null
        }

        return t
    }

    /// An integer literal argument of a construction that the type its
    /// parameter has in the inferred instance `t` cannot hold, `Box(300)`
    /// at a `Box<u8>` (OverloadResolution::_expected_literal_type chose u8
    /// for it). Typed at that type, which reports it as `var x: u8 = 300`
    /// is reported (SC075E), where the instance's own resolution would
    /// say no constructor takes it. True after reporting.
    priv fn _literal_overflows(self,
                               cands: *[*Decl],
                               args:  *[ArgInfo],
                               list:  FrozenList<*Expr>,
                               t:     *Type) -> bool {
        var over = false
        for var i: usize = 0; i < args->size(); ++i {
            if (*args)[i].lit != LitKind::Int {
                continue
            }

            var *want? = self._agreed_param_type(*cands, list, i, true, t)
            if want == &null || self.dyn()->ovl.literal_takes(&(*args)[i], want, true) {
                continue
            }

            self.dyn()->type_of((*args)[i].expr, want)
            over = true
        }

        return over
    }

    /// A construction `n` whose arguments are not inferred here, its head
    /// at `site` written as `gargs` on `owner`: read as if that list were
    /// complete, the defaults filling the rest, through the instance a
    /// nested class is named through. R032E (null, `n` poisoned) when a
    /// parameter has none. A C++ template with nothing written stays `seed`:
    /// clang deduces it.
    fn listed_construction(self,
                           n:     *Expr,
                           site:  SourceRange,
                           seed:  *Type,
                           owner: *Decl,
                           gargs: FrozenList<ChainType::GenericArg>) -> *Type? {
        if gargs.size() == 0 && decl_is_imported(self.dyn()->tu.record_decl(seed)) {
            return seed
        }

        var t: *Type? = self.dyn()->type_from_type_decl(
            owner,
            gargs,
            true,
            n,
            site,
        )

        var rt: *RecordType? = dyn_cast_if_present<RecordType>(
            canon_unqual(seed),
        )

        if t == &null || rt == &null || rt->outer == &null {
            return t
        }

        var sd = Deduction(self.dyn()->sc, &null)
        sd.bind_from_record(rt->outer)
        var sub: *Type? = sd.substitute(t)
        return if (sub != &null) => (sub) else => t
    }

    /// `T(args)` on a generic parameter. Typed as T when one of T's bounds
    /// promises a constructor that takes the arguments
    /// (decl_is_ctor_requirement): every instance's `X(args)` then exists,
    /// ConformanceChecking having found it, so `var t = T()` has a type to
    /// carry into `t.m()`. The arguments are a call of every constructor
    /// requirements of the bounds, Self as T, so a count or a type none takes
    /// is an error here, as at any call. A T whose bounds promise no
    /// constructor at all is the bound error `T{}` is (ControlTyping::
    /// _param_init); a `: type` T stays unknown, the backend's per instance.
    priv fn _param_ctor_call(self, n: *CallExpr, gp: *GenericParamDecl) -> *Type? {
        var t: *Type? = self.dyn()->sc->types->generic_param(
            NameLookup::representative(gp->owner),
            gp->index,
            gp->is_pack,
        )

        var cands = Substitution(self.dyn()->sc).bound_ctor_requirements(
            unwrap!(t),
            usize::MAX,
        )

        if cands.size() == 0 {
            self._type_args_blind(n)
            var cp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(t)
            if cp == &null {
                self.dyn()->mark_unknown(n)
                return &null
            }

            var ts = self.dyn()->tu.str(unwrap!(t))
            var what = if (n->args.size() == 0) => ("a constructor taking no arguments")
                       else => "a constructor taking these arguments"
            self.dyn()->needs_bound(
                n,
                unwrap!(cp),
                Substitution(self.dyn()->sc).bound_scopes(unwrap!(t)).size() > 0,
                f"building '{ts}' needs a bound that declares {what}",
            )

            return &null
        }

        var taken = self._ctor_requirement_takes(n, unwrap!(t), &cands)

        self._type_args_blind(n)
        if !taken {
            self.dyn()->poison_only(n)
            return &null
        }

        n->value_category = Expr::ValueCategory::RValue
        return t
    }

    /// Whether some requirement of `cands` takes the arguments of `n`, a
    /// construction of `t`, ranked as a call's are with `t` as the object
    /// (`Self` reads as `t`). Nothing of the ranking is kept: the arguments
    /// stay typed as written, for the instance to bind. False after the
    /// call's own error, or when an argument already has one.
    priv fn _ctor_requirement_takes(self, n: *CallExpr, t: *Type, cands: *[*Decl]) -> bool {
        var args: [ArgInfo]
        if !self.build_args(n->args, &args) || !self.narrow_args(cands, &args, true, t) {
            return false
        }

        var _ctx = OvlCallScope(&self.dyn()->ovl)
        self.dyn()->ovl.call_syntax = true
        self.dyn()->ovl.call_expr   = n
        // Two bounds asking for one shape are no tie, so only "none takes
        // them" is reported, as resolve() words it.
        if self.dyn()->ovl.any_viable(cands, &args, true, &null, &null, t) {
            return true
        }

        self.dyn()->ovl.resolve(
            cands,
            &args,
            true,
            n->range,
            self.dyn()->tu.head_spelling(t),
            t,
        )

        return false
    }

    priv fn _assoc_ctor_call(self, n: *CallExpr, rec: *Type) -> *Type? {
        self._type_args_blind(n)
        if Substitution(self.dyn()->sc).bounds_construct(rec, n->args.size()) {
            n->value_category = Expr::ValueCategory::RValue
            return rec
        }

        self.dyn()->tu.assoc_not_constructible(
            n->range,
            rec,
            f"{n->args.size()} argument(s)",
        )

        self.dyn()->poison_only(n)
        return &null
    }

    /// finish_call_args with no winner: there is no parameter to type an
    /// untyped literal against, so it takes its default (what clang will
    /// see it as), and a `name: value` wrapper takes its value's type.
    priv fn _finish_args_unselected(self, const args: [ArgInfo]) {
        for var i: usize = 0; i < args.size(); ++i {
            var *a = &(args)[i]
            // A bare `&null` has no parameter to read its pointer type from
            // while the constructor is undecided (a sibling argument is
            // instantiation-dependent): left untyped like
            // _type_args_dependent does, it goes out as `nullptr`, which
            // converts to the pointer the instance's constructor takes.
            // Typed against nothing it is SC076E "cannot infer".
            if a->lit == LitKind::NullPtr {
                self.dyn()->mark_unknown(a->expr)
            } else if a->lit != LitKind::None {
                self.dyn()->type_of(a->expr, &null)
            }

            if a->carrier == &null || a->carrier == a->expr {
                continue
            }

            if unwrap!(a->expr)->is_poisoned() {
                unwrap!(a->carrier)->poison()
            }

            unwrap!(a->carrier)->value_category = unwrap!(a->expr)->value_category
            self.dyn()->finish(unwrap!(a->carrier), unwrap!(a->expr)->type_)
        }
    }

    /// `f(args)` on a C++ object with `operator()` (a function object, a
    /// lambda's closure type, llvm::function_ref, ...): resolved over its
    /// `operator()` set exactly as `f.operator()(args)` is, with `f` the
    /// receiver, so a const object picks the const overload, a
    /// ref-qualified one sees the callee's category, and arity and argument
    /// types choose among overloads ([over.call.object], members only: a
    /// surrogate conversion-to-function-pointer is not looked for). The
    /// callee is only read as the object, never moved: it is not an
    /// argument. EmitIR writes the call as written, `f(args)`, which clang
    /// resolves to the same operator. Only a class type (the object itself,
    /// `(*p)(x)` through a pointer); a pointer to a functor is not callable,
    /// as in C++. False: no function object, the caller goes on as before;
    /// true: the call is typed (or reported), its type in `out`.
    priv fn _functor_call(self, n: *CallExpr, t: *Type?, out: *(*Type?)) -> bool {
        var *ct? = canon_unqual(t)
        if ct == &null || !isa<RecordType>(ct) {
            return false
        }

        var cands: [*Decl]
        self.dyn()->ml.lookup(
            t,
            DeclName::op_name(TokenKind::OpLParen, TokenKind::OpRParen),
            &cands,
        )

        if cands.size() == 0 {
            return false
        }

        self.dyn()->ovl.recv_cat = n->callee->value_category
        self._functor_next       = true
        var rt: *Type? = self._call_candidates(
            n,
            &cands,
            true,
            t,
            "op ()",
            &null,
            &null,
        )

        self._functor_next       = false
        self.dyn()->ovl.recv_cat = Expr::ValueCategory::LValue
        *out                     = rt
        return true
    }

    /// `f(args)` where `f` has the type of a bounds-checked generic parameter
    /// `t`: a body is checked once against its bounds, so the call needs one
    /// of them to declare `op ()` (generics.mdx, "Generic Bodies"). No bound
    /// does: R051E when `t` has none at all, R025E when it has bounds. A bound
    /// that does declare it is a call through the bound, which has no lowering
    /// yet (a witness call of the requirement), so it is the not-yet-supported
    /// error instead of a claim that `t` is not callable. False, nothing
    /// reported, for any other callee and for a `: type` parameter, whose
    /// calls the instance resolves.
    priv fn _param_not_callable(self, n: *CallExpr, t: *Type?) -> bool {
        var gp: *GenericParamDecl? = self.dyn()->tu.op_checked_param(t)
        if gp == &null {
            return false
        }

        var bound: [*Type] = Substitution(self.dyn()->sc).bound_scopes(
            unwrap!(t),
        )

        var cands: [*Decl]
        for var i: usize = 0; i < bound.size(); ++i {
            self.dyn()->ml.lookup(
                bound[i],
                DeclName::op_name(TokenKind::OpLParen, TokenKind::OpRParen),
                &cands,
            )
        }

        var ts = self.dyn()->tu.str(t)
        if cands.size() > 0 {
            self.dyn()->fail(
                n,
                DiagID::SC116E,
                f"calling a value of type '{ts}' through the 'op ()' of its bound is not yet supported",
            )

            return true
        }

        self.dyn()->needs_bound(
            n,
            unwrap!(gp),
            bound.size() > 0,
            f"calling a value of type '{ts}' needs a bound that declares 'op ()'",
        )

        return true
    }

    /// `v.len()`: a length field (`len`, `length`, `count`) called as if
    /// it were a method, on a receiver whose length is its `size()`. One
    /// SC062E naming `size()`, with the fix-it; the chain is poisoned so
    /// AccessCheck does not add the private field's SC242E to it. False,
    /// with nothing reported, for any other callee: the plain SC062E stands.
    priv fn _size_field_called(self, n: *CallExpr) -> bool {
        var ce: *ChainExpr? = dyn_cast_if_present<ChainExpr>(
            self.dyn()->tu.strip_parens(n->callee),
        )

        if ce == &null || unwrap!(ce)->steps.size() == 0 {
            return false
        }

        var st: *ChainExpr::Step = unwrap!(ce)->steps.get(
            unwrap!(ce)->steps.size() - 1,
        )

        if st->name == &null || !isa_and_present<FieldDecl>(st->resolved_decl) {
            return false
        }

        var info_or: *ChainInfo? = self.dyn()->chain_info(unwrap!(ce))
        if info_or == &null {
            return false
        }

        // typed locals: a narrowed read in this generic body reaches the
        // backend as the nullable wrapper
        var info: *ChainInfo = unwrap!(info_or)
        if info->receiver == &null || !info->has_receiver {
            return false
        }

        var recv: *Type = unwrap!(info->receiver)

        var nm: string = self.dyn()->sc->ctx->get_spelling(unwrap!(st->name)->name)
        if nm != "len" && nm != "length" && nm != "count" {
            return false
        }

        // Interned, not probed: a file that never spells `size` has no imm
        // for it, and the lookup re-keys it into each scope's own table.
        var im: u32 = self.dyn()->sc->imm_table()->intern_ident_copy("size")

        var cands: [*Decl]
        self.dyn()->ml.lookup(recv, DeclName::ident(im), &cands)

        var found = false
        for var i: usize = 0; i < cands.size() && !found; ++i {
            var f: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() || f->params.size() != 1 {
                continue
            }

            var *p? = f->params[0]
            found = p != &null && unwrap!(p)->is_self
        }

        if !found {
            return false
        }

        var at:  SourceRange = unwrap!(st->name)->range
        var rec: string      = self.dyn()->tu.str(canon_unqual(recv))
        var b = self.dyn()->sc->diag->report(
            DiagID::SC062E,
            at.start,
            f"'{nm}' is a field of '{rec}', not a method; its length is 'size()'",
        )

        b.first(at)
        b.fix(at, "size", "call 'size()'")
        b.emit()
        self.dyn()->poison_only(unwrap!(ce))
        self.dyn()->poison_only(n)
        return true
    }

    /// Call `n` of generic closure `owner` (ClosureExpr::generic_owner,
    /// closures.mdx Generic Closures), whose `fn` type is `fp`: its
    /// parameters bound from the written generic arguments, the rest
    /// deduced from each argument at a parameter that names them, as a
    /// generic function's call deduces. A conflicting second binding is left
    /// to the argument's conversion to report. The instance is registered,
    /// so the body's uses are reached at its arguments (ConformanceChecking)
    /// and EmitIR spells them on the call, and the callee is typed as the
    /// instance: `fp` at those arguments, which is returned. Null after a
    /// parameter no argument deduces, reported.
    priv fn _closure_instance(self,
                              n:     *CallExpr,
                              fp:    *FunctionPointerType,
                              owner: *FunctionDecl) -> *FunctionPointerType? {
        var ded  = Deduction(self.dyn()->sc, &self.dyn()->conv)
        var gps  = owner->generic_params
        var name = self.dyn()->sc->ctx->get_spelling(owner->name)
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(n->callee))
        if ni != &null && ni->has_arg_list() {
            if ni->generic_args.size() > gps.size() {
                GenericArgs(self.dyn()->sc).check_arity(
                    owner,
                    name,
                    gps,
                    ni->generic_args.size(),
                    true,
                    ni->range,
                )

                return &null
            }

            var eargs: [*Type]
            if explicit_canon_args(&ni->generic_args, &eargs) {
                for var i: usize = 0; i < eargs.size(); ++i {
                    ded.bind(owner, i as u32, eargs[i])
                }
            }
        }

        for var i: usize = 0; i < n->args.size() && i < fp->params.size(); ++i {
            var *a = n->args[i]
            // a parameter the written arguments fixed (substitute is null
            // while one it names is unbound) types its argument in the loop
            // after, against that type
            var *sp? = ded.substitute(fp->params[i])
            if is_null_addr(a) || (sp != &null && !sp->is_dependent()) {
                continue
            }

            // `&x` at an `@inout` parameter deduces from `x`.
            var mo:     *Expr? = mode_marker_operand(a)
            var target: *Expr  = if (mo != &null) => (unwrap!(mo)) else => a
            var at:     *Type? = self.dyn()->type_of(target, &null)
            if at != &null && !target->is_poisoned() {
                ded.unify(fp->params[i], at, true)
            }
        }

        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || ded.lookup(owner, gp->index) != &null {
                continue
            }

            var tn = self.dyn()->sc->ctx->get_spelling(gp->name)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC063E,
                n->range.start,
                f"cannot call '{name}': its generic parameter '{tn}' is not deduced from the arguments",
            )

            b.first(n->range)
            b.note(gp->range.start, named_declared_here(tn))->child_first(
                gp->range,
            )

            b.emit()
            return &null
        }

        // In a generic body an argument's type may still be a parameter of
        // the declaration around the closure, which no instance can name.
        var targs: [*Type]
        if !ded.bound_args(owner, &targs) {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC116E,
                n->range.start,
                f"a call of generic closure '{name}' with an argument of a generic parameter's type is not yet supported",
            )

            b.first(n->range)
            b.emit()
            return &null
        }

        var *it? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(ded.substitute(fp)),
        )

        if it == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        n->instance = self.dyn()->sc->instances->instance_for(
            owner,
            &targs,
            self.dyn()->sc->ctx->fid,
            self.dyn()->sc->ctx,
        )

        // through the parentheses of `(f)(x)` too
        var *c? = n->callee
        while c != &null {
            unwrap!(c)->type_ = it
            var *pe? = dyn_cast_if_present<ParenExpr>(c)
            c = if (pe != &null) => (unwrap!(pe)->inner) else => &null
        }

        return it
    }

    /// Call through a function-pointer-typed value, or a C++ reference to
    /// one (`v[0](3)` on a `vector` of function pointers).
    priv fn _call_through(self, n: *CallExpr, t: *Type?) -> *Type? {
        if t == &null {
            self._type_args_blind(n)
            if !n->callee->is_poisoned() {
                self.dyn()->mark_unknown(n)
            } else {
                self.dyn()->poison_only(n)
            }

            return &null
        }

        // C++ subscript or accessor gives a `T&`, the callable (or function
        // object) is its referee; cv stays so a const object picks the const
        // operator()
        t = peel_ref(t)

        // A nullable callable proven non-null here is called through its
        // value (Compiler/Spec/Nullables.md#narrowed-reads); one that is not is the nullness error.
        if self.dyn()->tu.nullable_inner(t) != &null
            && self.dyn()->flow.read_value(n->callee, false) == NULL_READ_NARROWED {
            t = n->callee->type_
        } else if self.dyn()->tu.nullable_inner(t) != &null {
            var o = self.dyn()->flow.read_value(n->callee, true)
            if o == NULL_READ_REFUSED {
                self._type_args_blind(n)
                self.dyn()->poison_only(n)
                return &null
            }
        }

        var ft: *Type? = self.dyn()->tu.strip_nullable(t)
        if ft != t {
            // A nullable callable is not callable: there is no code to run on
            // the null side, and nothing implicitly unwraps it here either.
            self._type_args_blind(n)
            self.dyn()->fail(
                n,
                DiagID::SC098E,
                f"'{self.dyn()->tu.str(t)}' may be null; unwrap it before calling, with '??' or 'unwrap!()'",
            )

            return &null
        }

        var fobj_ty: *Type? = null
        if self._functor_call(n, ft, &fobj_ty) {
            return fobj_ty
        }

        ft = canon_unqual(ft) // a `const` callable calls the same code.
        if ft == &null || !isa<FunctionPointerType>(ft) {
            self._type_args_blind(n)
            if self._size_field_called(n) {
                return &null
            }

            if self._param_not_callable(n, ft) {
                return &null
            }

            self.dyn()->fail(
                n,
                DiagID::SC062E,
                f"'{self.dyn()->tu.str(t)}' is not callable",
            )

            return &null
        }

        var *fp = cast<FunctionPointerType>(ft)

        // No candidate set and no deduction: one signature, arguments
        // positional, each converted to its own parameter type. An
        // unprototyped C import declares no parameters to check against, so
        // the arguments are typed on their own and the declaration is trusted.
        // That is exactly what C does with `void f()`.
        if fp->is_unprototyped {
            self._type_args_blind(n)
            return fp->return_type
        }

        if n->args.size() < fp->params.size() {
            self._closure_defaults(n, fp->params.size())
        }

        if n->args.size() != fp->params.size() {
            self._type_args_blind(n)
            self.dyn()->fail(
                n,
                DiagID::SC099E,
                f"'{self.dyn()->tu.str(ft)}' takes {fp->params.size()} argument(s), {n->args.size()} given",
            )

            return &null
        }

        // A generic closure's own parameters are deduced from this call's
        // arguments; the arguments are then typed against that instance of
        // its signature, as through any `fn` value.
        var *gc? = called_generic_closure(n)
        if gc != &null && gc->generic_owner != &null {
            var ifp: *FunctionPointerType? = self._closure_instance(
                n,
                fp,
                unwrap!(gc->generic_owner),
            )

            if ifp == &null {
                self._type_args_blind(n)
                self.dyn()->poison_only(n)
                return &null
            }

            fp = unwrap!(ifp)
        }

        var bad = false
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            if is_null_addr(a) {
                continue
            }

            var *pt = fp->params[i]
            var mode = if (i < fp->modes.size()) => (fp->modes[i]) else => ParamMode::Value

            if mode == ParamMode::Inout {
                // The type's `@inout` position: the argument is the operand of
                // a `&` marker, or (tolerated, warned) an unmarked lvalue. It
                // is judged as a `T&` binding, exactly as a declared
                // parameter's would be, and lends no type to a literal.
                var ca: *UnaryOperatorExpr? = const_addr_arg(a)
                if ca != &null {
                    self._const_addr_to_inout(
                        ca,
                        f"parameter {i + 1} of '{self.dyn()->tu.str(ft)}'",
                    )

                    bad = true
                    continue
                }

                var _op:    *Expr? = mode_marker_operand(a)
                var *target        = if (_op != &null) => (_op) else => a
                self.dyn()->type_of(target, &null)
                if target->is_poisoned() {
                    if _op != &null {
                        a->poison()
                    }

                    bad = true
                    continue
                }

                if _op == &null {
                    var ub = self.dyn()->sc->diag->report(
                        DiagID::SC097E,
                        a->range.start,
                        f"argument to {LangAttrs::quoted(LangAttrs::param_inout())} parameter {i + 1} of '{self.dyn()->tu.str(ft)}' must be marked with '&'",
                    )

                    ub.first(a->range)
                    ub.insert(a->range.start, "&", "mark the argument with '&'")
                    ub.emit()
                }

                var view: *Type? = null
                if target->type_ != &null {
                    var lref: *Type? = self.dyn()->sc->types->cxx_lref(
                        canon_unqual(pt),
                    )

                    var r = self.dyn()->conv.implicit_arg(
                        target->type_,
                        lref,
                        target->value_category,
                        const_lvalue(target),
                    )

                    // `&a` for `@inout x: [T;]`: a view of a's storage, as
                    // _commit_marker binds it.
                    if r == ImplicitRank::None
                        && _op != &null
                        && self.dyn()->conv.inout_slice_view(
                            target->type_,
                            pt,
                            target->value_category,
                            const_lvalue(target),
                        ) {
                        r    = ImplicitRank::Converted
                        view = canon_unqual(pt)
                    }

                    if canon_has_atomic(target->type_) {
                        self.dyn()->fail(
                            target,
                            DiagID::SC097E,
                            self.dyn()->ovl.atomic_inout_reason(pt),
                        )

                        bad = true
                        continue
                    }

                    if r == ImplicitRank::None {
                        self.dyn()->fail(
                            target,
                            DiagID::SC097E,
                            f"cannot pass '{self.dyn()->tu.str(target->type_)}' to an {LangAttrs::quoted(LangAttrs::param_inout())} parameter of type '{self.dyn()->tu.str(pt)}'; an {LangAttrs::quoted(LangAttrs::param_inout())} argument must be a mutable lvalue",
                        )

                        bad = true
                        continue
                    }
                }

                if _op != &null {
                    // Never typed as address-of on this path: the type said
                    // `@inout` before the node was reached. Commit it as its
                    // operand and record it as done for the RAV's later visit.
                    var *u = cast<UnaryOperatorExpr>(a)
                    u->is_mode_marker = true
                    u->value_category = Expr::ValueCategory::LValue
                    self.dyn()->finish(
                        a,
                        if (view != &null) => (view) else => _op->type_,
                    )
                }

                var marker: *Expr? = null

                if _op != &null {
                    marker = a
                }


                self.dyn()->flow.inout_arg( // Compiler/Spec/Nullables.md#weakening.
                    target,
                    marker,
                )

                continue
            }

            // The parameter type is the EXPECTED type, not a post-hoc check:
            // an untyped literal argument takes it the same way it would
            // through an overload set (§5). `@move` ranks by value.
            self.dyn()->type_of(a, pt)
            if a->is_poisoned() {
                bad = true
                continue
            }

            // A zero-sized value for a `void` parameter: evaluated, dropped.
            if self.dyn()->tu.zst_to_void_arg(a->type_, pt) {
                continue
            }

            // An array for a runtime-array parameter, as a declared function
            // takes it: the callee checks the length.
            if self.dyn()->conv.binds_runtime_param(a->type_, pt) {
                continue
            }

            if !self.dyn()->check_convertible(a, pt) {
                bad = true
            }

            self.dyn()->flow.pass_pointer(a, pt)
            if is_mutable_lref(pt) {
                self.dyn()->flow.call_writes(
                    a,
                    false,
                    NullWhy::Passed,
                    a->range,
                )
            }
        }

        if bad {
            self.dyn()->poison_only(n)
            return &null
        }

        // A closure holding pointers may write what they point at (3.7).
        self.dyn()->flow.call_value(n->callee, n->range)
        if fp->return_type == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        return fp->return_type
    }
}
