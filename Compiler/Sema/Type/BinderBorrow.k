/// --- The Kairo Project -------------------- Sema/Type/BinderBorrow.k --- ///
///
/// The advice a change to a borrowing binder gets.
///
///   \detail
///     A plain `for` or `case` binder whose type cannot be copied borrows its
///     element in place, read-only (VariableDecl::borrows; control-flow.mdx,
///     Loop binders). It is const to every rule, so each change to it:
///     an assignment, a compound assignment, a call of a method that is not
///     `const`, an `@inout` or `*T` argument, a transfer that would move it
///     away, is refused where that rule is checked. (A `case` binder whose
///     match owns its scrutinee is moved out instead: MoveCheck,
///     _take_payload.) Those sites call here
///     for the part that is about the binder: why it is read-only and how to
///     get a value that can be changed.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    EnumDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    ClosureExpr,
    ParenExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::MatchCase
import AST::Node::Types::{
    FunctionPointerType,
    PointerType,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import AST::ZeroSized::plain_enum_zero_sized
import Diagnostic::DiagBuilder::DiagBuilder
import Sema::Check::ClassLifecycle::cannot_copy
import Sema::Check::Conformance::ConformanceChecking
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// `vd` is a plain binder that borrows: written without `const`, read-only
/// because its type cannot be copied.
pub fn is_borrowing_binder(vd: *VariableDecl?) -> bool {
    return vd != &null && vd->borrows && vd->storage != StorageClass::Const
}

/// A `const` binder of a payload of type `t` may as well hold a copy of it:
/// a number, a `bool`, a `char`, a pointer, a slice, an enum with no payload
/// or a nullable of one. MatchLowering then copies it at the arm's entry
/// where the arm may write the scrutinee, so the binder keeps the value that
/// was matched.
pub fn binder_copies(tu: *TypeUtil, t: *Type?) -> bool {
    var *c? = canon_unqual(t)
    if c == &null {
        return false
    }

    var *inner? = tu->nullable_inner(c)
    if inner != &null {
        return binder_copies(tu, inner)
    }

    if isa<BuiltinType>(c) {
        return cast<BuiltinType>(c)->builtin != BuiltinKind::Void
    }

    if isa<PointerType>(c) || isa<FunctionPointerType>(c) || tu->is_slice(c) {
        return true
    }

    var *en? = dyn_cast_if_present<EnumDecl>(tu->record_decl(c))
    return en != &null && !en->is_adt && !plain_enum_zero_sized(en)
}

/// Whether an arm takes a pointer to one of its binders.
class BinderAddressScan derives RecursiveASTVisitor<BinderAddressScan> {
    pub var  found: bool          = false
    priv var _vd:   *VariableDecl = unset_ptr<VariableDecl>()

    fn BinderAddressScan(self, vd: *VariableDecl) {
        self._vd = vd
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->op_token.kind == TokenKind::OpAmp && self._inside(n->operand) {
            self.found = true
        }

        return !self.found
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        for var i: usize = 0; i < n->captures.size(); ++i {
            var *c = n->captures.get(i)
            if c->by_ptr && c->name != &null && unwrap!(c->name)->resolved_decl == self._vd {
                self.found = true
            }
        }

        return !self.found
    }

    /// `e` is the binder or a field of it: `v`, `v.f`, but not `v->f`.
    priv fn _inside(self, e: *Expr) -> bool {
        var *x = e
        while !is_null_addr(x) {
            if isa<ParenExpr>(x) {
                x = cast<ParenExpr>(x)->inner
                continue
            }

            if !isa<ChainExpr>(x) {
                break
            }

            var *c = cast<ChainExpr>(x)
            for var i: usize = 0; i < c->steps.size(); ++i {
                if c->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot {
                    return false
                }
            }

            x = unwrap!(c->base)
        }

        return !is_null_addr(x)
            && isa<NamedIdentExpr>(x)
            && cast<NamedIdentExpr>(x)->resolved_decl == self._vd
    }
}

/// The arm `mc` takes a pointer to its binder `vd`: `&v`, or a closure's
/// `|&v|`. It points at the payload, so the binder is no copy.
pub fn binder_address_taken(mc: *MatchCase, vd: *VariableDecl) -> bool {
    var scan = BinderAddressScan(vd)
    if mc->body != &null {
        scan.dispatch_stmt(unwrap!(mc->body))
    } else if mc->expression != &null {
        scan.dispatch_expr(unwrap!(mc->expression))
    }

    return scan.found
}

/// The binder `vd` of the arm `mc` names the payload where it lies, so it
/// reads whatever a write to the scrutinee leaves there: a `const` one that
/// is no copy (binder_copies), and a `var` one that borrows. One of a generic
/// parameter's type may, in some instance.
pub fn binder_in_place(tu: *TypeUtil, mc: *MatchCase, vd: *VariableDecl) -> bool {
    if vd->type_ == &null {
        return false
    }

    if vd->storage != StorageClass::Const {
        return vd->borrows || vd->borrow_inst
    }

    return !binder_copies(tu, vd->type_) || binder_address_taken(mc, vd)
}

/// The way to a value that outlives a change to what `vd` was matched in.
pub fn binder_copy_advice(sc: *SemaContext, vd: *VariableDecl) -> string {
    var tu  = TypeUtil(sc)
    var *c? = tu.as_value(vd->type_)
    if c == &null || c->is_dependent() {
        return ""
    }

    var nm = sc->ctx->get_spelling(vd->name)
    if ConformanceChecking(sc).copy_method(c) != &null {
        return f", or keep a copy: 'var mine = {nm}.copy()'"
    }

    return if (cannot_copy(sc, c)) => ("") else => f", or keep a copy: 'var mine = {nm}'"
}

/// The borrowing plain binder a change through `e` reaches: `x`, a field
/// path or an element of it (`x.f`, `x[i]`), its address (`&x`), parens
/// aside. Null for anything else.
pub fn borrowed_binder_of(e: *Expr) -> *VariableDecl? {
    var *x = e
    while !is_null_addr(x) {
        if isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
            continue
        }

        if isa<ChainExpr>(x) {
            x = unwrap!(cast<ChainExpr>(x)->base)
            continue
        }

        if isa<SubscriptExpr>(x) {
            x = cast<SubscriptExpr>(x)->base
            continue
        }

        if isa<UnaryOperatorExpr>(x)
            && cast<UnaryOperatorExpr>(x)->op_token.kind == TokenKind::OpAmp {
            x = cast<UnaryOperatorExpr>(x)->operand
            continue
        }

        break
    }

    if is_null_addr(x) || !isa<NamedIdentExpr>(x) {
        return &null
    }

    var *vd? = dyn_cast_if_present<VariableDecl>(
        cast<NamedIdentExpr>(x)->resolved_decl,
    )

    return if (is_borrowing_binder(vd)) => (vd) else => &null
}

/// The notes for a change to `vd`, a borrowing binder: where it is bound,
/// why it is read-only, and the two ways to a value that can be changed.
pub fn note_borrowed_binder(sc: *SemaContext, b: *DiagBuilder, vd: *VariableDecl) {
    var tu  = TypeUtil(sc)
    var nm  = sc->ctx->get_spelling(vd->name)
    var *c? = tu.as_value(vd->type_)
    var ts  = if (c != &null) => (tu.str(c)) else => "its type"
    var how = f"in a 'for', bind '*{nm}' to change the element in place"
    if c != &null && !c->is_dependent() && ConformanceChecking(sc).copy_method(c) != &null {
        how = f"bind a local to change a copy, 'var mine = {nm}.copy()', or {how}"
    }

    b->note(
        vd->name.range.start,
        f"the binder '{nm}' borrows its element in place, read-only, because '{ts}' cannot be copied; {how}",
    )->child_first(vd->name.range)
}
