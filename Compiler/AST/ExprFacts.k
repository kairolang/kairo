/// --- The Kairo Project ------------------------------ AST/ExprFacts.k --- ///
///
/// Reading an expression's shape: the expression inside its
/// parentheses, and the declaration a call names.
///
///   \detail
///     A call's callee is a name (`f(x)`) or a chain whose last step is the
///     function (`a::f(x)`, `o.f(x)`), each possibly parenthesized; anything
///     else is a call through a value and names no declaration. The passes
///     that ask "what does this call name" differ in which of the call's
///     other slots they also read, so those are options (CalleeOpt) on one
///     reader.
///
///   Layer: AST. Imports AST only.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_noexcept_value,
    is_global_storage,
    peel_ref,
}
import AST::Kind::ExprKind::ExprKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    EvalExpr,
    IfExpr,
    ImplicitBoundaryCastExpr,
    InitField,
    ListLiteralExpr,
    MatchExpr,
    NamedArgExpr,
    NamedInitializerExpr,
    PackExpansionExpr,
    ParenExpr,
    RangeExpr,
    StmtExpr,
    SubscriptExpr,
    TryCatchExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    BindingShorthand,
    ExpressionStmt,
    RangedForStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    ChainType,
    FixedArrayType,
}
import AST::OperatorFacts::OperatorFacts
import Support::FlagSet::{
    FlagBit,
    FlagSet,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// `e` without the parentheses around it, however many; null for null.
pub fn strip_parens(e: *Expr?) -> *Expr? {
    var *x? = e
    while x != &null && isa<ParenExpr>(x) {
        x = cast<ParenExpr>(x)->inner
    }

    return x
}

/// The value arms of an `if`, `match` or `try` expression in source
/// order (null: a block arm); false for any other expression. The one list
/// the typers, literal_expr_shape's ranking and
/// Conversion::noexcept_value read.
pub fn value_arms_of(e: *Expr, arms: *[*Expr?]) -> bool {
    var ie: *IfExpr? = dyn_cast_if_present<IfExpr>(e)

    if ie != &null {
        arms->push(unwrap!(ie)->then_expr)
        for var i: usize = 0; i < unwrap!(ie)->else_ifs.size(); ++i {
            arms->push(unwrap!(ie)->else_ifs.get(i)->body)
        }

        arms->push(unwrap!(ie)->else_expr)
        return true
    }

    var me: *MatchExpr? = dyn_cast_if_present<MatchExpr>(e)

    if me != &null {
        for var i: usize = 0; i < unwrap!(me)->cases.size(); ++i {
            arms->push(unwrap!(me)->cases.get(i)->expression)
        }

        return true
    }

    var te: *TryCatchExpr? = dyn_cast_if_present<TryCatchExpr>(e)

    if te == &null {
        return false
    }

    arms->push(unwrap!(te)->try_expr)
    for var i: usize = 0; i < unwrap!(te)->catch_arms.size(); ++i {
        arms->push(unwrap!(te)->catch_arms.get(i)->body)
    }

    return true
}

/// The expression whose value `e` gives through parentheses and blocks;
/// with `lone` only through a block that is nothing else. The block of a
/// lowered `try` is the value itself.
pub fn given_value(e: *Expr?, lone: bool) -> *Expr? {
    var *x? = strip_parens(e)
    while isa_and_present<StmtExpr>(x) && cast<StmtExpr>(unwrap!(x))->tried == &null {
        var *b = cast<StmtExpr>(unwrap!(x))->body
        var n  = b->body.size()
        var *s? = if (n == 1 || n > 1 && !lone) => (dyn_cast_if_present<ExpressionStmt>(
                      b->body[n - 1],
                  ))
                  else => &null
        if s == &null {
            break
        }

        x = strip_parens(s->expr)
    }

    return x
}

/// The choice FieldForm made of the value of a field: `e`, or what `e` defers
/// (UnaryOperatorExpr::deferred) or names, a local made for it. Its type is
/// the field's at the instance, and not `e->type_`. Null for any other value.
pub fn field_choice(e: *Expr?) -> *IfExpr? {
    var *x? = strip_parens(e)
    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
    if u != &null && u->deferred {
        x = strip_parens(u->operand)
    }

    var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
    if id != &null {
        var *v? = dyn_cast_if_present<VariableDecl>(id->resolved_decl)
        return if (v != &null && v->auto_copy) => (field_choice(v->init)) else => &null
    }

    var *n? = dyn_cast_if_present<IfExpr>(x)
    return if (n != &null && n->field_of != &null) => n else => &null
}

/// The value written for a field: `e`, or what FieldForm put beside its other
/// number types.
pub fn written_value(e: *Expr?) -> *Expr? {
    var *n? = field_choice(e)
    return if (n != &null) => (n->else_expr) else => e
}

/// The values brace initializer `e` names, in the order written; none for any
/// other expression.
pub fn init_fields(e: *Expr?) -> FrozenList<InitField> {
    var *n? = dyn_cast_if_present<NamedInitializerExpr>(e)
    if n != &null {
        return n->fields
    }

    var *a? = dyn_cast_if_present<AnonInitializerExpr>(e)
    return if (a != &null) => (a->fields) else => FrozenList<InitField>()
}

/// The literal of `m`, an `assert` message after StringLowering, its bytes
/// decoded, or null when `m` is no plain string literal: the constructor
/// call StringLowering made of it, spanning the literal alone, has it as its
/// bytes argument. A call that merely takes a literal argument (`f("x")`)
/// spans more than the literal. A compile_error!'s is the literal itself
/// (EvalIfFolding::_per_instance_diag).
pub fn message_literal(m: *Expr?) -> *StringLiteralExpr? {
    var *own? = dyn_cast_if_present<StringLiteralExpr>(m)
    if own != &null {
        return own
    }

    var *call? = dyn_cast_if_present<CallExpr>(m)
    if call == &null || call->args.size() == 0 {
        return &null
    }

    var *a  = *call->args.get(0)
    var *c? = dyn_cast<TypeCastExpr>(a)
    if c != &null {
        a = c->operand
    }

    var *lit? = dyn_cast<StringLiteralExpr>(a)
    return if (lit != &null && lit->range == call->range) => (lit) else => &null
}

/// `e` binds looser than a postfix form appended to it, so an edit that
/// appends one wraps `e` in parentheses: `as` after a binary operator, an
/// assignment, a range or an `if` expression (whose `else` would take the
/// cast); a member call (`member`) after those and after a prefix
/// operator, a cast or `unsafe`.
pub fn needs_parens_before_postfix(e: *Expr?, member: bool) -> bool {
    if e == &null {
        return false
    }

    if isa<BinaryOperatorExpr>(e)
        || isa<AssignOperatorExpr>(e)
        || isa<RangeExpr>(e)
        || isa<IfExpr>(e) {
        return true
    }

    if !member {
        return false
    }

    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
    return (u != &null && u->is_prefix()) || isa<TypeCastExpr>(e) || isa<UnsafeExpr>(e)
}

/// One side of a type comparison without its parentheses and its
/// `eval`: the prefix binds tighter than `==`, so `eval typeof x == i32`
/// holds it on the side.
pub fn typeof_side(e: *Expr?) -> *Expr? {
    var *x? = strip_parens(e)
    while x != &null && isa<EvalExpr>(x) {
        x = strip_parens(cast<EvalExpr>(x)->operand)
    }

    return x
}

/// `e` is an `if` expression every arm of which (through parentheses and
/// nested ifs) is an lvalue of type `join`, the expression's own: the arms
/// are emitted as written, so the C++ conditional is an lvalue. An arm that
/// converts to the join, reads a narrowed nullable or never returns is no
/// lvalue of it. One const arm makes the conditional const (`any_const`),
/// as [expr.cond]/4 converts the other arm to it. Sema binds by this rule
/// and the emitter must agree with it, so both call this one.
pub fn if_of_lvalues(e: *Expr?, join: *Type?, any_const: *bool) -> bool {
    var *x? = strip_parens(e)
    if x == &null || join == &null || !isa<IfExpr>(x) {
        return false
    }

    var *n = cast<IfExpr>(x)
    if !lvalue_arm(n->then_expr, join, any_const) || !lvalue_arm(n->else_expr, join, any_const) {
        return false
    }

    for var i: usize = 0; i < n->else_ifs.size(); ++i {
        if !lvalue_arm(n->else_ifs.get(i)->body, join, any_const) {
            return false
        }
    }

    return true
}

fn lvalue_arm(arm: *Expr?, join: *Type?, any_const: *bool) -> bool {
    var *y? = strip_parens(arm)
    if y == &null || y->type_ == &null || _arm_converts(y, join) {
        return false
    }

    if isa<IfExpr>(y) {
        return if_of_lvalues(y, join, any_const)
    }

    if y->value_category != Expr::ValueCategory::LValue {
        return false
    }

    if const_lvalue(y) {
        *any_const = true
    }

    return true
}

/// An lvalue's const-ness as far as a reference parameter can see it: a
/// `const` binding or parameter, or a `const T&`-typed result. Only a
/// plain `T&` reads it: a const lvalue does not bind there.
pub fn const_lvalue(e: *Expr?) -> bool {
    var *x? = strip_parens(e)
    if x == &null {
        return false
    }

    if x->type_ != &null {
        // The type says so: `*p` through a `*const i32`, a field of a
        // const object, a `const T&` result.
        var t: *Type? = x->type_
        if isa_and_present<CXXLValueRefType>(t) {
            t = cast<CXXLValueRefType>(unwrap!(t))->referee
        }

        if canon_has_const(t) {
            return true
        }
    }

    if !isa<NamedIdentExpr>(x) {
        return false
    }

    var *d? = cast<NamedIdentExpr>(x)->resolved_decl
    if isa_and_present<VariableDecl>(d) {
        return cast<VariableDecl>(unwrap!(d))->is_const()
    }

    if isa_and_present<ParamDecl>(d) {
        return cast<ParamDecl>(unwrap!(d))->is_const
    }

    return false
}

/// The `unsafe` prefix written directly on a subscript (`unsafe v[i]`;
/// UnsafeExpr::grouped is false) that `e` is, parentheses aside. Null for a
/// bare subscript and for anything else, `unsafe (v[i])` included.
pub fn subscript_prefix(e: *Expr?) -> *UnsafeExpr? {
    var *u? = dyn_cast_if_present<UnsafeExpr>(strip_parens(e))
    if u == &null || u->grouped || !isa_and_present<SubscriptExpr>(u->operand) {
        return &null
    }

    return u
}

/// What an allocation constructs when its operand is `e`: `e`, or the
/// operand of the `unsafe` prefix written directly on it (`@create unsafe
/// T(x)`, `@cxx::new unsafe T(x)`; UnsafeExpr::grouped is false). The
/// prefix stays in the tree, so the construction is typed as a direct
/// `unsafe T(x)` and selects the same constructor. One prefix only:
/// `unsafe unsafe T(x)` and `unsafe (T(x))` are returned as they are, no
/// construction.
pub fn construction_of(e: *Expr?) -> *Expr? {
    var *u? = dyn_cast_if_present<UnsafeExpr>(e)
    if u == &null || u->grouped {
        return e
    }

    return u->operand
}

/// `e` without its parentheses and every `unsafe` around it.
pub fn strip_unsafe(e: *Expr?) -> *Expr? {
    var *x? = strip_parens(e)
    while x != &null && isa<UnsafeExpr>(x) {
        x = strip_parens(cast<UnsafeExpr>(x)->operand)
    }

    return x
}

/// The subscript `e` is, parentheses aside, with or without an `unsafe`
/// prefix written directly on it (subscript_prefix): a write through the
/// prefix marks, types and lowers the subscript under it. Null for
/// anything else.
pub fn subscript_of(e: *Expr?) -> *SubscriptExpr? {
    var *u? = subscript_prefix(e)
    if u != &null {
        return dyn_cast_if_present<SubscriptExpr>(u->operand)
    }

    return dyn_cast_if_present<SubscriptExpr>(strip_parens(e))
}

/// Steps [0, `upto`) of `ch` are `.field` / `.0` steps: the object
/// they reach is a member of the chain's base.
pub fn member_path(ch: *ChainExpr, upto: usize) -> bool {
    if upto > ch->steps.size() {
        return false
    }

    for var i: usize = 0; i < upto; ++i {
        var *st = ch->steps.get(i)
        if is_null_addr(st)
            || st->access_kind != ChainExpr::AccessKind::Dot
            || st->is_operator()
            || st->generic_args.size() > 0 {
            return false
        }
    }

    return true
}

/// The innermost expression that is a subscript (subscript_of) and whose
/// element `e` is or is a field of: writing `x[i].a` writes `x[i]`, and,
/// the container of a place being a place, then what its base is an element
/// of. Through parentheses and `.field` / `.0` steps, not through `->`,
/// `*p` or a call: what they reach is not the container's own storage. `.`
/// never reads through a pointer (R027E), so the path stays in the element.
/// Null when there is none.
pub fn place_subscript(e: *Expr?) -> *Expr? {
    var *x? = strip_parens(e)
    while x != &null && subscript_of(x) == &null {
        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch == &null || !member_path(unwrap!(ch), ch->steps.size()) {
            return &null
        }

        x = strip_parens(ch->base)
    }

    return x
}

/// A binder of `n` is `*x`: the loop points into the elements.
pub fn for_by_pointer(n: *RangedForStmt) -> bool {
    for var i: usize = 0; i < n->bindings.size(); ++i {
        var *b = n->bindings.get(i)
        if !is_null_addr(b) && b->shorthand.has(BindingShorthand::Pointer) {
            return true
        }
    }

    return false
}

/// The base of the element `e` is or is a field of (`p->u` of
/// `unwrap!(p->u[0]).v`), parentheses and `unwrap!` looked through; null when
/// `e` steps through no subscript.
pub fn element_base(e: *Expr?) -> *Expr? {
    var *x? = e
    while x != &null {
        var *s? = subscript_of(x)
        if s != &null {
            return s->base
        }

        var *y = unwrap!(strip_parens(x))
        if isa<UnwrapExpr>(y) {
            x = cast<UnwrapExpr>(y)->operand
        } else if isa<ChainExpr>(y) {
            x = cast<ChainExpr>(y)->base
        } else {
            break
        }
    }

    return &null
}

/// `e` without its parentheses, and without an `unsafe` prefix that is the
/// place its subscript is (`unsafe v[i] = x`, `&unsafe v[i]`; typed an
/// lvalue): the expression a walk of a typed place steps from. A prefixed
/// subscript read for its value is a value, and stays.
pub fn strip_place(e: *Expr?) -> *Expr? {
    var *u? = subscript_prefix(e)
    if u != &null && u->is_lvalue() {
        return u->operand
    }

    return strip_parens(e)
}

/// The place a builtin assignment, `++` or `--` writes, parentheses aside;
/// null for any other expression, a write through a declared operator
/// included.
pub fn write_target(e: *Expr?) -> *Expr? {
    var *x? = strip_parens(e)
    var *a? = dyn_cast_if_present<AssignOperatorExpr>(x)
    if a != &null {
        return if (a->resolved_op == &null) => (a->lhs) else => &null
    }

    var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
    if u == &null || u->resolved_op != &null {
        return &null
    }

    var k = u->op_token.kind
    return if (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus) => (u->operand)
           else => &null
}

/// The place under every write `e` is: `v[i]` of `++(v[i] = x)`. `e` itself
/// when it writes nothing.
pub fn written_root(e: *Expr?) -> *Expr? {
    var *x? = e
    var *t? = write_target(x)
    while t != &null {
        x = t
        t = write_target(x)
    }

    return x
}

/// `e` is a temporary at the backend: a prvalue or a member of one. An
/// if-expression is a `?:`, an lvalue only while every arm is one of its
/// type: a `T` beside a `T?` converts, which makes a `T?`, and a `!` arm is
/// a lambda call, a prvalue. A view of a temporary array lives to the end of
/// the full-expression and no longer. `unsafe e` is the object `e` is, which
/// `through_unsafe` asks for; to a check it is the value it is typed as
pub fn is_temporary(e_in: *Expr?, through_unsafe: bool = false) -> bool {
    var *e? = if (through_unsafe) => (strip_unsafe(e_in)) else => (strip_parens(e_in))
    if e == &null {
        return false
    }

    var *n? = dyn_cast_if_present<IfExpr>(e)
    if n == &null {
        return e->is_rvalue() || e->is_xvalue()
    }

    if _temporary_arm(n->then_expr, n->type_, through_unsafe)
        || _temporary_arm(n->else_expr, n->type_, through_unsafe) {
        return true
    }

    for var i: usize = 0; i < n->else_ifs.size(); ++i {
        if _temporary_arm(n->else_ifs.get(i)->body, n->type_, through_unsafe) {
            return true
        }
    }

    return false
}

/// The arm `e` of an `if` of type `join` is another type, so what the `if`
/// gives is made from it
priv fn _arm_converts(e: *Expr, join: *Type?) -> bool {
    return e->type_ != &null
        && join != &null
        && canon_unqual(peel_ref(e->type_)) != canon_unqual(peel_ref(join))
}

priv fn _temporary_arm(e: *Expr?, join: *Type?, through_unsafe: bool) -> bool {
    if e == &null {
        return false
    }

    if _arm_converts(unwrap!(e), join) {
        return true
    }

    var *t? = dyn_cast_if_present<BuiltinType>(canon_unqual(e->type_))
    return (t != &null && t->builtin == BuiltinKind::Never) || is_temporary(e, through_unsafe)
}

/// The category of a field step `st`, read off the object it is a field
/// of (`obj`, a value): a member of a temporary (`g().v`, `S{v: 1}.v`) is an
/// xvalue, as in C++. Through `->` the object is the pointee, an lvalue
/// whatever the pointer was; a static field named through a type is one too,
/// and so is a C++ reference member, which names the object it refers to.
/// `st` has its type (resolved_type)
pub fn field_category(st: *ChainExpr::Step, obj: Expr::ValueCategory) -> Expr::ValueCategory {
    var *t? = if (st->resolved_type != &null) => (unwrap!(st->resolved_type)->canonical) else => &null
    if peel_ref(t) != t {
        return Expr::ValueCategory::LValue
    }

    if st->access_kind == ChainExpr::AccessKind::Arrow
        || st->access_kind == ChainExpr::AccessKind::QuestionArrow
        || st->access_kind == ChainExpr::AccessKind::ColonColon
        || obj == Expr::ValueCategory::LValue {
        return Expr::ValueCategory::LValue
    }

    return Expr::ValueCategory::XValue
}

/// The statement whose value statement expression `se` yields: its last
/// statement when that is an expression statement and the block's type is
/// neither void nor `!`, else null. That statement is read, not run for
/// effect: a lowering that drops its result, or a form that leaves its
/// trailing value out, makes the block void where its type promises a
/// value. `untyped` is what a block with no type yet (a `: type` body's)
/// counts as: a value or not.
pub fn stmt_expr_value(se: *StmtExpr, untyped: bool) -> *ExpressionStmt? {
    var *b? = se->body
    if b == &null || b->body.size() == 0 {
        return &null
    }

    var *t? = canon_unqual(se->type_)
    if t == &null {
        if !untyped {
            return &null
        }
    } else if isa<BuiltinType>(t) {
        var k = cast<BuiltinType>(t)->builtin
        if k == BuiltinKind::Void || k == BuiltinKind::Never {
            return &null
        }
    }

    return dyn_cast_if_present<ExpressionStmt>(b->body[b->body.size() - 1])
}

/// `e` was left untyped for the instance to decide (a duck call or
/// operator in a `: type` body), not one that failed or one the walk has
/// not reached.
pub fn expr_instance_typed(e: *Expr?) -> bool {
    return e != &null && e->type_ == &null && !e->is_poisoned() && e->is_instantiation_dependent()
}

/// `t` (under qualifiers and a reference) as a runtime array, `[T; n]`
/// with a run-time `n`: its canonical, or null.
pub fn runtime_array_of(t: *Type?) -> *FixedArrayType? {
    if t == &null {
        return &null
    }

    var *c? = if (t->canonical != &null) => (t->canonical) else => t
    var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(peel_ref(c)))
    if a == &null || !a->runtime_extent {
        return &null
    }

    return a
}

/// `from` is a runtime array and `to` a fixed array of a known length, or
/// the reverse: the two never bind without `as`, which checks the length.
pub fn array_length_kinds_differ(from: *Type?, to: *Type?) -> bool {
    var *fa? = dyn_cast_if_present<FixedArrayType>(canon_unqual(peel_ref(from)))
    var *ta? = dyn_cast_if_present<FixedArrayType>(canon_unqual(peel_ref(to)))
    if fa == &null || ta == &null {
        return false
    }

    return fa->runtime_extent && ta->has_number() || ta->runtime_extent && fa->has_number()
}

/// The extent a runtime-array local is sized by: the one its declared type
/// writes, else the count of the `[x; n]` it is built from; null for any
/// other variable.
pub fn runtime_array_extent(n: *VariableDecl) -> *Expr? {
    if runtime_array_of(n->type_) == &null {
        return &null
    }

    var *sa? = dyn_cast_if_present<FixedArrayType>(n->type_)
    if sa != &null && sa->runtime_extent && sa->size_expr != &null {
        return sa->size_expr
    }

    var *fill? = dyn_cast_if_present<ListLiteralExpr>(n->init)
    if fill != &null {
        return fill->repeat_count
    }

    return &null
}

/// The extent parameter `p: [T; n]` writes, which its argument's length is
/// checked against at entry; null for any other parameter.
pub fn runtime_param_extent(p: *ParamDecl?) -> *Expr? {
    if p == &null || is_null_addr(p) {
        return &null
    }

    var *ty? = dyn_cast_if_present<FixedArrayType>(p->type_)
    return if (ty == &null || !ty->runtime_extent) => &null else => ty->size_expr
}

/// Parameter `p` of `f` crosses the boundary as the pointer to its first
/// element, and no length with it: a runtime-array parameter of an
/// `ffi "c"` function written in Kairo. Its array type, or null for any
/// other parameter. An `ffi "c++"` function takes the view, as a Kairo one
/// does. Rows are not one: RuntimeArrayLowering stops at them.
pub fn ffi_runtime_array(f: *FunctionDecl?, p: *ParamDecl?) -> *FixedArrayType? {
    if f == &null || p == &null || f->is_imported() || !f->is_ffi_c() {
        return &null
    }

    var *a? = runtime_array_of(unwrap!(p)->type_)
    return if (a != &null && runtime_array_of(unwrap!(a)->element) == &null) => (a) else => &null
}

/// The extent of the rows of runtime array local `n`, `n` in `[[T; n]; m]`,
/// as its declared type writes it; null when its element is no runtime
/// array.
pub fn runtime_rows_extent(n: *VariableDecl) -> *Expr? {
    var *sa? = dyn_cast_if_present<FixedArrayType>(n->type_)
    if sa == &null || runtime_array_extent(n) == &null {
        return &null
    }

    var *row? = dyn_cast_if_present<FixedArrayType>(sa->element)
    if row == &null || !row->runtime_extent {
        return &null
    }

    return row->size_expr
}

/// `e` is `x.size()` on a runtime array `x`: `x`, else null. The length is
/// the object's own, read off it with no slice view in between (rows of a
/// run-time length have none).
pub fn runtime_size_base(e0: *Expr?) -> *Expr? {
    var *c? = dyn_cast_if_present<CallExpr>(strip_parens(e0))
    if c == &null || c->args.size() != 0 || is_null_addr(c->callee) {
        return &null
    }

    var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(c->callee))
    if ch == &null || ch->base == &null || ch->steps.size() != 1 {
        return &null
    }

    // a lowering may have put the receiver's slice view in already
    var *b? = strip_parens(ch->base)
    var *v? = dyn_cast_if_present<ImplicitBoundaryCastExpr>(b)
    if v != &null {
        b = unwrap!(v)->original
    }

    var *st = ch->steps.get(0)
    if st->name == &null
        || st->is_operator()
        || !st->generic_args.is_empty()
        || st->access_kind != ChainExpr::AccessKind::Dot
        || unwrap!(st->name)->ctx->get_spelling(unwrap!(st->name)->name) != "size"
        || b == &null
        || runtime_array_of(unwrap!(b)->type_) == &null {
        return &null
    }

    return b
}

/// The fixed array `n` indexes when the access gets a run-time bounds
/// check, else null: a builtin subscript (no `op []`) by one index (not a
/// range) of a complete `[T; N]`, known or generic extent, whose index no
/// pass proved in range (SubscriptExpr::in_bounds). EmitPlan reads it to
/// write the check's helper and EmitIR to spell the check, so the two agree.
pub fn checked_array_index(n: *SubscriptExpr?) -> *FixedArrayType? {
    if n == &null
        || n->in_bounds
        || n->resolved_op != &null
        || is_null_addr(n->base)
        || is_null_addr(n->index) {
        return &null
    }

    if n->base->type_ == &null || n->index->kind == ExprKind::RangeExpr {
        return &null
    }

    var *bt? = unwrap!(n->base->type_)->canonical
    if bt == &null {
        bt = n->base->type_
    }

    var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(bt))
    if a == &null || a->is_incomplete {
        return &null
    }

    return a
}

/// The lane vector or mask `n` indexes with a run-time bounds check, or
/// null: a lane read or write whose index is not proven in range.
pub fn checked_lane_index(n: *SubscriptExpr?) -> *LaneVectorType? {
    if n == &null
        || n->in_bounds
        || n->resolved_op != &null
        || is_null_addr(n->base)
        || is_null_addr(n->index)
        || n->base->type_ == &null {
        return &null
    }

    var *bt? = unwrap!(n->base->type_)->canonical
    if bt == &null {
        bt = n->base->type_
    }

    return dyn_cast_if_present<LaneVectorType>(canon_unqual(bt))
}

/// A lane query call as `word`, the name after `__builtin_simd_`
/// (`is_vector`, `is_mask` or `lane_count`), and `t`, the canonical of its
/// type argument; `word` empty for any other expression or an unresolved T.
pub class LaneQuery {
    pub var word: string
    pub var t:    *Type? = null
}

/// The `__builtin_simd_*` name `e0` calls, or empty: a call of a lane
/// form, which no declaration resolves.
pub fn lane_form_callee(e0: *Expr?) -> string {
    var *c? = dyn_cast_if_present<CallExpr>(strip_parens(e0))
    if c == &null {
        return ""
    }

    var *id? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(c->callee))
    if id == &null || id->resolved_decl != &null {
        return ""
    }

    var nm = id->ctx->get_spelling(id->name)
    return if (nm.starts_with("__builtin_simd_")) => (nm) else => ""
}

pub fn lane_query_of(e0: *Expr?) -> LaneQuery {
    var q   = LaneQuery{}
    var *c? = dyn_cast_if_present<CallExpr>(strip_parens(e0))
    if c == &null || c->args.size() != 0 {
        return q
    }

    var nm   = lane_form_callee(c)
    var *id? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(c->callee))
    if id == &null || id->generic_args.size() != 1 {
        return q
    }

    if nm != "__builtin_simd_is_vector"
        && nm != "__builtin_simd_is_mask"
        && nm != "__builtin_simd_lane_count" {
        return q
    }

    var *a = id->generic_args.get(0)
    if a->name != &null || is_null_addr(a->ty) || a->ty->canonical == &null {
        return q
    }

    q.word = nm[15..].copy()
    q.t    = a->ty->canonical
    return q
}

/// The value of a lane query on a concrete `t`: 1 or 0 for the two
/// predicates, N for `lane_count` (0 when `t` is no lane type, which Sema
/// reported).
pub fn lane_query_value(const q: LaneQuery) -> u64 {
    var *v? = dyn_cast_if_present<LaneVectorType>(canon_unqual(q.t))
    if q.word == "lane_count" {
        return if (v != &null) => (v->lanes as u64) else => 0
    }

    var yes = v != &null && (v->is_mask == (q.word == "is_mask"))
    return if (yes) => (1 as u64) else => 0
}

/// The slots callee_decl reads besides the callee's own resolved_decl.
/// With none set the answer is what the callee expression is bound to.
/// The subscript on the left of the plain `=` `asn` that Sema resolved to
/// the setter form of `op []=` (OperatorFacts::is_subscript_setter), or
/// null. The assignment is then one call of that setter, with the
/// subscript's index and the assignment's right side as its arguments.
pub fn setter_store_target(asn: *AssignOperatorExpr?) -> *SubscriptExpr? {
    if asn == &null || asn->op_token.kind != TokenKind::OpEqual || is_null_addr(asn->lhs) {
        return &null
    }

    var *s? = subscript_of(asn->lhs)
    if s == &null || s->resolved_op == &null {
        return &null
    }

    var *f? = dyn_cast_if_present<FunctionDecl>(s->resolved_op)
    if f == &null || !OperatorFacts::is_subscript_setter(f) {
        return &null
    }

    return s
}

pub enum CalleeOpt derives u8 {
    /// A construction: `ctor_decl`, when it is a function, is the callee.
    /// One that is not a function (a record built with no constructor) is
    /// passed over and the callee expression answers.
    CtorDecl = 1 << 0,

    /// A call of a value through its `op ()`: `functor_op` is the callee.
    /// Read after `ctor_decl`.
    FunctorOp = 1 << 1,

    /// A bare name not yet bound whose overload cell holds exactly one
    /// declaration names that declaration.
    CandidateCell = 1 << 2,

    /// A chain's last step with no resolved_decl answers with its name
    /// node's resolved_decl.
    StepName = 1 << 3,
}

/// CalleeOpt's variants are its FlagSet's bits (Support/FlagSet.k).
extend CalleeOpt impl FlagBit<u8> {
    inline fn bit(const self) -> u8 {
        return self as u8
    }
}

/// The generic closure `d` holds: `d` is a `var` or `const` of a function
/// body with no written type, initialized with a closure that declares
/// generic parameters, the one form a generic closure is kept and called in
/// (closures.mdx, Generic Closures). Null for any other declaration.
pub fn generic_closure_of(d: *Decl?) -> *ClosureExpr? {
    var *v? = dyn_cast_if_present<VariableDecl>(d)
    if v == &null
        || v->init == &null
        || (v->storage != StorageClass::Var && v->storage != StorageClass::Const)
        || is_global_storage(v) {
        return &null
    }

    // a written type is one `fn` signature, which a generic closure has not
    if v->type_ != &null && unwrap!(v->type_)->range.is_valid() {
        return &null
    }

    var *c? = dyn_cast_if_present<ClosureExpr>(strip_parens(v->init))
    if c == &null || c->generic_params.size() == 0 {
        return &null
    }

    return c
}

/// The generic closure `call` calls by its variable's name, or null.
pub fn called_generic_closure(call: *CallExpr?) -> *ClosureExpr? {
    if call == &null {
        return &null
    }

    var *ni? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(call->callee))
    if ni == &null {
        return &null
    }

    return generic_closure_of(ni->resolved_decl)
}

/// The declaration the callee expression `callee` names: through
/// parentheses, a name's resolved_decl or a chain's last step's. Null for
/// null, for an unbound name, and for a callee that is neither (a call
/// through a value). Of `opts` only CandidateCell and StepName apply.
pub fn callee_expr_decl(callee: *Expr,
                        opts:   FlagSet<CalleeOpt, u8> = FlagSet<CalleeOpt, u8>()) -> *Decl? {
    var *c? = strip_parens(callee)
    if c == &null {
        return &null
    }

    if isa<NamedIdentExpr>(c) {
        var *ni = cast<NamedIdentExpr>(c)
        if ni->resolved_decl == &null
            && opts.has(CalleeOpt::CandidateCell)
            && ni->candidate_cell != &null
            && unwrap!(ni->candidate_cell)->size() == 1 {
            return unwrap!(ni->candidate_cell)->get(0)
        }

        return ni->resolved_decl
    }

    if isa<ChainExpr>(c) {
        var *ch = cast<ChainExpr>(c)
        if ch->steps.size() == 0 {
            return &null
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        if last->resolved_decl == &null && opts.has(CalleeOpt::StepName) && last->name != &null {
            return unwrap!(last->name)->resolved_decl
        }

        return last->resolved_decl
    }

    return &null
}

/// `x.m` / `p->m`: the callee holds the object the method runs on. In
/// `Type::m(obj, ...)` the object is an argument (object_arg).
pub fn callee_binds_receiver(callee: *Expr?) -> bool {
    var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(callee))
    if ch == &null || ch->steps.size() == 0 {
        return false
    }

    return ch->steps.get(ch->steps.size() - 1)->access_kind != ChainExpr::AccessKind::ColonColon
}

/// The argument call `c` of method `f` runs on: the first one of
/// `Type::m(obj, ...)`, and the `self` a base initializer starts with. Null
/// where the callee holds the object (`x.m()`, a `fn` object), where the call
/// makes it (a construction), and for an `f` without a `self`.
pub fn object_arg(c: *CallExpr?, f: *FunctionDecl?) -> *Expr? {
    if c == &null
        || f == &null
        || f->params.size() == 0
        || is_null_addr(f->params[0])
        || !f->params[0]->is_self
        || c->args.size() == 0
        || is_null_addr(c->args[0])
        || c->ctor_decl != &null
        || c->functor_op != &null
        || callee_binds_receiver(c->callee) {
        return &null
    }

    return c->args[0]
}

/// The explicit generic arguments written on the name `callee` calls
/// (`f<3>()`, `m::f<i32>()`: a chain's last step), through parentheses.
/// Null for a callee that is neither a name nor a chain. A chain's earlier
/// steps (`Box<i64>::sz()`) are not read.
pub fn callee_generic_args(callee: *Expr?) -> *FrozenList<ChainType::GenericArg>? {
    var *c? = strip_parens(callee)
    if c == &null {
        return &null
    }

    if isa<NamedIdentExpr>(c) {
        return &cast<NamedIdentExpr>(c)->generic_args
    }

    if isa<ChainExpr>(c) {
        var *ch = cast<ChainExpr>(c)
        if ch->steps.size() == 0 {
            return &null
        }

        return &ch->steps.get(ch->steps.size() - 1)->generic_args
    }

    return &null
}

/// The canonicals of explicit generic arguments `gargs`, in order, pushed
/// to `out`. False at the first one that is named or not resolved to a
/// canonical; `out` then holds the ones before it, and a caller that binds
/// all or none clears it. Resolving the arguments is the caller's.
pub fn explicit_canon_args(gargs: *FrozenList<ChainType::GenericArg>, out: *[*Type]) -> bool {
    for var i: usize = 0; i < gargs->size(); ++i {
        var *a = gargs->get(i)
        if a->name != &null || is_null_addr(a->ty) || a->ty->canonical == &null {
            return false
        }

        out->push(unwrap!(a->ty->canonical))
    }

    return true
}

/// The declaration `call` calls: the slots `opts` selects, in CalleeOpt's
/// order, then callee_expr_decl of its callee. Null for a null call. The
/// result is a function, or whatever else the callee is bound to (a
/// record, for a construction read without CtorDecl); a caller that wants
/// a function casts.
pub fn callee_decl(call: *CallExpr?,
                   opts: FlagSet<CalleeOpt, u8> = FlagSet<CalleeOpt, u8>()) -> *Decl? {
    if call == &null {
        return &null
    }

    if opts.has(CalleeOpt::CtorDecl)
        && call->ctor_decl != &null
        && isa_and_present<FunctionDecl>(call->ctor_decl) {
        return call->ctor_decl
    }

    if opts.has(CalleeOpt::FunctorOp) && call->functor_op != &null {
        return call->functor_op
    }

    return callee_expr_decl(call->callee, opts)
}

/// An expansion `xs...` stands ahead of argument `i` of `list`, so the
/// arguments ahead of `i` do not say how many parameters are
pub fn past_expansion(list: FrozenList<*Expr>, i: usize) -> bool {
    for var k: usize = 0; k < i && k < list.size(); ++k {
        if !is_null_addr(list[k]) && isa_and_present<PackExpansionExpr>(strip_parens(list[k])) {
            return true
        }
    }

    return false
}

/// The place in `view`, the parameters of `f` that the arguments `list` go
/// to, of the positional argument `i`; usize::MAX where it is the instance's
/// to say. A pack expansion's length is unknown: an argument before every
/// expansion counts from the front, which a pack of `f` ends, one after every
/// expansion from the back, which a pack, a defaulted parameter or a C `...`
/// leaves unknown. A named argument before `i` stops the count from the
/// front, one after it the count from the back
pub fn arg_place(list:       FrozenList<*Expr>,
                 i:          usize,
                 f:          *FunctionDecl,
                 const view: [*ParamDecl]) -> usize {
    var front = true
    var back  = !f->ffi_c_variadic
    for var k: usize = 0; k < list.size(); ++k {
        if is_null_addr(list[k])
            || !isa<NamedArgExpr>(list[k])
                && !isa_and_present<PackExpansionExpr>(strip_parens(list[k])) {
            continue
        }

        front = front && k > i
        back  = back && k < i
    }

    if front {
        for var j: usize = 0; j <= i && j < view.size(); ++j {
            if view[j]->is_pack {
                return usize::MAX
            }
        }

        return i
    }

    if !back || list.size() - i > view.size() {
        return usize::MAX
    }

    for p in view {
        if p->is_pack || p->has_default || p->default_val != &null || p->default_thunk != &null {
            return usize::MAX
        }
    }

    return view.size() - (list.size() - i)
}

/// The place in `view` of argument `i` of `list` (arg_place) behind an
/// expansion; `counted`, its place with one parameter for each argument, for
/// any other argument and where only the instance knows
pub fn arg_place_or(list:       FrozenList<*Expr>,
                    i:          usize,
                    f:          *FunctionDecl,
                    const view: [*ParamDecl],
                    counted:    usize) -> usize {
    if !past_expansion(list, i) {
        return counted
    }

    var at = arg_place(list, i, f, view)
    return if (at != usize::MAX) => at else => counted
}

/// `e` calls or reads what a header declares as a pointer to a `noexcept`
/// function: a plain `unsafe fn` to Kairo, and to C++ a type of its own
pub fn reads_noexcept_fn(e: *Expr?) -> bool {
    var *x?    = strip_unsafe(e)
    var *call? = dyn_cast_if_present<CallExpr>(x)
    if call != &null {
        return decl_noexcept_value(callee_decl(call))
    }

    var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
    if id != &null {
        return decl_noexcept_value(id->resolved_decl)
    }

    var *ch? = dyn_cast_if_present<ChainExpr>(x)
    return ch != &null
        && ch->steps.size() > 0
        && decl_noexcept_value(
            ch->steps.get(ch->steps.size() - 1)->resolved_decl,
        )
}

/// Per argument of `n`, a call of `f` by name with its arguments in the
/// parameters' order (after CallLowering), the parameter it is passed to:
/// a pack takes several, and `self` is an argument only `with_self`. An
/// argument behind an expansion goes where arg_place_or says
pub fn params_of_args(n: *CallExpr, f: *FunctionDecl, with_self: bool = false) -> [*ParamDecl] {
    var ps: [*ParamDecl]
    for var i: usize = 0; i < f->params.size(); ++i {
        var *p = f->params[i]
        if !is_null_addr(p) && (with_self || !p->is_self) {
            ps.push(p)
        }
    }

    var out: [*ParamDecl]
    for p in ps {
        var takes: usize = 1
        if p->is_pack {
            takes = if (n->args.size() + 1 > ps.size()) => (n->args.size() + 1 - ps.size())
                    else => 0
        }

        for var k: usize = 0; k < takes; ++k {
            out.push(p)
        }
    }

    for var i: usize = 0; i < n->args.size(); ++i {
        var at = arg_place_or(n->args, i, f, ps, usize::MAX)
        if at >= ps.size() {
            continue
        }

        // expansions of no elements leave more arguments than parameters
        while out.size() <= i {
            out.push(ps[at])
        }

        out[i] = ps[at]
    }

    return out
}

/// The name a callee is written with: `f` in `a::f` and `x.f`. Null for one
/// that ends in none: a value (`make()`), an operator step (`s.op+`), a tuple
/// index (`t.0`)
pub fn callee_name(callee: *Expr?) -> *NamedIdentExpr? {
    var *c?  = strip_parens(callee)
    var *ch? = dyn_cast_if_present<ChainExpr>(c)
    if ch != &null && ch->steps.size() > 0 {
        return ch->steps.get(ch->steps.size() - 1)->name
    }

    return dyn_cast_if_present<NamedIdentExpr>(c)
}

/// A call of `__builtin_bitcast` by that name: its callee, or null. That
/// bitcast is an eval operation for every type; the caller checks the callee
/// is the library's (decl_in_library), which this file cannot see.
pub fn bitcast_callee(e0: *Expr?) -> *FunctionDecl? {
    var *c? = dyn_cast_if_present<CallExpr>(strip_parens(e0))
    if c == &null || c->args.size() != 1 {
        return &null
    }

    var *id? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(c->callee))
    if id == &null || id->ctx->get_spelling(id->name) != "__builtin_bitcast" {
        return &null
    }

    return dyn_cast_if_present<FunctionDecl>(callee_decl(c))
}
