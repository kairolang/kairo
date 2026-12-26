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

import AST::DeclFacts::is_class_object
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
    isa_and_present,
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
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::FreeVarScan
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    cannot_copy,
    lifecycle_of,
}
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
/// a number, a `bool`, a `char`, a pointer (an `unsafe fn` too), a slice, an
/// enum with no payload or a nullable of one. MatchLowering then copies it at
/// the arm's entry where the arm may write the scrutinee, so the binder keeps
/// the value that was matched.
pub fn binder_copies(tu: *TypeUtil, t: *Type?) -> bool {
    var *c? = canon_unqual(t)
    if c == &null {
        return false
    }

    var *inner? = tu->nullable_inner(c)
    if inner != &null {
        return binder_copies(tu, inner) || _no_byte(tu, inner)
    }

    if isa<BuiltinType>(c) {
        return cast<BuiltinType>(c)->builtin != BuiltinKind::Void
    }

    if isa<PointerType>(c) || tu->is_slice(c) {
        return true
    }

    // An `fn` value owns the closure it holds: a copy has captures of its own,
    // and one that holds a move-only value cannot be made.
    if isa<FunctionPointerType>(c) {
        return lifecycle_of(tu->sc)->facts_of_type(c).trivially_copyable == LifecycleTri::Yes
    }

    var *en? = dyn_cast_if_present<EnumDecl>(tu->record_decl(c))
    return en != &null && !en->is_adt && !_no_byte(tu, c)
}

/// `t` is a plain enum with one variant, stored in no byte.
priv fn _no_byte(tu: *TypeUtil, t: *Type?) -> bool {
    return plain_enum_zero_sized(
        dyn_cast_if_present<EnumDecl>(tu->record_decl(t)),
    )
}

/// A match on `e`, a value of type `t`, reads it where it lies: a place whose
/// type is a class. A number, a plain enum or a temporary is copied before the
/// first arm, so nothing an arm does changes what a binder holds.
pub fn match_in_place(e: *Expr, t: *Type?) -> bool {
    return e->is_lvalue() && is_class_object(canon_unqual(t))
}

/// Whether an arm takes a pointer to one of its binders.
class BinderAddressScan derives RecursiveASTVisitor<BinderAddressScan> {
    pub var  found: bool          = false
    priv var _vd:   *VariableDecl = unset_ptr<VariableDecl>()

    fn BinderAddressScan(self, vd: *VariableDecl) {
        self._vd = vd
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->op_token.kind == TokenKind::OpAmp && _binder_root(n->operand, true) == self._vd {
            self.found = true
        }

        return !self.found
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        for var i: usize = 0; i < n->captures.size() && !self.found; ++i {
            var *c = n->captures.get(i)
            if c->by_ptr {
                self.found = if (c->name != &null) => (unwrap!(c->name)->resolved_decl == self._vd)
                    else => self._names(n)
            }
        }

        return !self.found
    }

    /// The body of `n`, which captures `|*|`, names the binder.
    priv fn _names(self, n: *ClosureExpr) -> bool {
        var free = FreeVarScan()
        if n->body_block != &null {
            free.run(n->body_block)
        }

        if n->body_expr != &null {
            free.dispatch_expr(n->body_expr)
        }

        return self._vd in free.free
    }
}

/// The arm `mc` takes a pointer to its binder `vd`: `&v`, or a closure's
/// `|&v|` or `|*|`. It points at the payload, so the binder is no copy.
pub fn binder_address_taken(mc: *MatchCase, vd: *VariableDecl) -> bool {
    var scan = BinderAddressScan(vd)
    if mc->body != &null {
        scan.dispatch_stmt(unwrap!(mc->body))
    } else if mc->expression != &null {
        scan.dispatch_expr(unwrap!(mc->expression))
    }

    return scan.found
}

/// The binder `vd` is of a plain enum with one variant or another type stored
/// in no byte that copies as its bytes: no write changes what it reads.
pub fn binder_sizeless(tu: *TypeUtil, vd: *VariableDecl) -> bool {
    var *c? = canon_unqual(vd->type_)
    return _no_byte(tu, c)
        || tu->is_zero_sized(c)
            && lifecycle_of(tu->sc)->facts_of_type(c).trivially_copyable == LifecycleTri::Yes
}

/// The binder `vd` of the arm `mc` names the payload where it lies, so it
/// reads whatever a write to the scrutinee leaves there: a `const` one that
/// is no copy (binder_copies), and a `var` one that borrows. One of a generic
/// parameter's type may, in some instance.
pub fn binder_in_place(tu: *TypeUtil, mc: *MatchCase, vd: *VariableDecl) -> bool {
    if vd->type_ == &null || vd->loaded || binder_sizeless(tu, vd) {
        return false
    }

    if vd->storage != StorageClass::Const {
        return vd->borrows || vd->borrow_inst
    }

    return !binder_copies(tu, vd->type_) || binder_address_taken(mc, vd)
}

/// The binder `vd` of the arm `mc` holds a value of its own that costs nothing
/// to copy, so MatchLowering takes it before the arm's guard runs: the arm
/// reads what the guard was given, whatever the guard writes.
pub fn binder_kept(tu: *TypeUtil, mc: *MatchCase, vd: *VariableDecl) -> bool {
    return vd->type_ != &null && binder_copies(tu, vd->type_) && !binder_in_place(tu, mc, vd)
}

/// The way to a value that outlives a change to what `vd` was matched in.
pub fn binder_copy_advice(sc: *SemaContext, vd: *VariableDecl) -> string {
    var tu  = TypeUtil(sc)
    var *c? = tu.as_value(vd->type_)
    if c == &null
        || c->is_dependent()
        || isa_and_present<FunctionPointerType>(
            canon_unqual(tu.strip_nullables(c)),
        ) {
        return "" // whether an `fn` value can be copied is known when it runs.
    }

    var nm = sc->ctx->get_spelling(vd->name)
    if ConformanceChecking(sc).copy_method(c) != &null {
        return f", or keep a copy: 'var mine = {nm}.copy()'"
    }

    return if (cannot_copy(sc, c)) => ("") else => f", or keep a copy: 'var mine = {nm}'"
}

/// `x` reads the binder `vd` after a change to `pl`, which it was matched in;
/// `how` (or empty) says what changed it, at `at`. `guarded`: a guard did,
/// before the arm of `vd` was entered, so no read in the arm comes first.
pub fn refuse_changed_binder(sc:        *SemaContext,
                             x:         *Expr,
                             vd:        *VariableDecl,
                             const pl:  string,
                             const how: string,
                             at:        SourceRange,
                             guarded:   bool = false) {
    var nm = sc->ctx->get_spelling(vd->name)
    var b = sc->diag->report(
        DiagID::SC001E,
        x->range.start,
        f"'{nm}' is read after a change to '{pl}', which it was matched in",
    )

    b.first(x->range)
    if at.is_valid() {
        b.note(at.start, how)->child_first(at)
    } else if how.size() > 0 {
        b.note(how)
    }

    var way = f"'{nm}' names the value inside '{pl}', not a copy of it; read it before the change{binder_copy_advice(sc, vd)}"
    if guarded {
        way = f"a guard that may change '{pl}' runs before this arm reads '{nm}' from it; test inside the arm, or match a copy"
    }

    b.note(vd->name.range.start, way)->child_first(vd->name.range)
    b.emit()
    x->poison()
}

/// The variable `e` is, or is reached through: `x`, a field path or an element
/// of it (`x.f`, `x[i]`), its address (`&x`), parens aside. `within`: only
/// where `e` is a part of its value, so neither `x->f` nor `x[i]`.
priv fn _binder_root(e: *Expr, within: bool = false) -> *Decl? {
    var *x = e
    while !is_null_addr(x) {
        if isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        } else if isa<ChainExpr>(x) {
            var *c = cast<ChainExpr>(x)
            for var i: usize = 0; within && i < c->steps.size(); ++i {
                if c->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot {
                    return &null
                }
            }

            x = unwrap!(c->base)
        } else if !within && isa<SubscriptExpr>(x) {
            x = cast<SubscriptExpr>(x)->base
        } else if !within
            && isa<UnaryOperatorExpr>(x)
            && cast<UnaryOperatorExpr>(x)->op_token.kind == TokenKind::OpAmp {
            x = cast<UnaryOperatorExpr>(x)->operand
        } else {
            break
        }
    }

    return if (!is_null_addr(x) && isa<NamedIdentExpr>(x)) => (cast<NamedIdentExpr>(
               x,
           )->resolved_decl)
           else => &null
}

/// The borrowing plain binder a change through `e` reaches (_binder_root).
/// Null for anything else.
pub fn borrowed_binder_of(e: *Expr) -> *VariableDecl? {
    var *vd? = dyn_cast_if_present<VariableDecl>(_binder_root(e))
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
