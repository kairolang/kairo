/// --- The Kairo Project -------------------- Sema/Check/Move/Returns.k --- ///
///
///   MoveCheck, part: `return`. The returned value is transferred out of the
///   body (an expression body is that `return`), then the pending finally
///   bodies run and the body is left (Exits.k). A `return` of a condition from
///   a `bool` function, or of a call of the function's own `T?` type, leaves
///   once per outcome of the call from the state that outcome reaches, so the
///   function's record carries its callee's (_forwards).
///
///   \par Boundary
///     Called by Stmts.k (ReturnStmt) and Exprs.k (an expression body). Writes
///     `_returning` and `_st`; the value goes through Transfers.k, the exits
///     through Exits.k.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::Node::Base::Expr
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    MOVE_ON_FALSE,
    MOVE_ON_NON_NULL,
    MOVE_ON_NULL,
    MOVE_ON_OTHER,
    MOVE_ON_RETURN,
    MOVE_ON_TRUE,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import Optimize::LocalDisposition::record_real_transfer
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Check::Move::Args
import Sema::Check::Move::Conds
import Sema::Check::Move::Copies
import Sema::Check::Move::Disarm
import Sema::Check::Move::Exits
import Sema::Check::Move::Flow
import Sema::Check::Move::Frames::CondStates
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::move_join
import Sema::Check::Move::Transfers
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// `return v`, or an expression body's value `v`: the body leaves
    /// with the outcome `v` is (_return_kind). A value that is a call's
    /// outcome (_forwards) leaves once per outcome of the call, from the
    /// state that outcome reaches (_cond), so the function moves what its
    /// callee moves on the outcome it returns: `return q.push(&v)` leaves
    /// `v` moved-from only on `true` when `push` does.
    prot fn _return(self, v: *Expr?) {
        var kind = self._return_kind(v)
        var nul  = kind == (MOVE_ON_NULL | MOVE_ON_NON_NULL)
        if !self._forwards(v, kind) {
            self.dispatch_expr(v)
            self._return_value(v)
            self._run_finallys_to(0)
            self._exit(kind)
            self._returning = &null
            self._st.dead   = true
            return
        }

        var r = CondStates{}
        if nul {
            r = self._null_cond(v)
        } else {
            r = self._cond(v)
        }

        if !r.split {
            self._st = move_join(r.t, r.f)
            self._return_value(v)
            self._run_finallys_to(0)
            self._exit(kind)
            self._returning = &null
            self._st.dead   = true
            return
        }

        // `v` is a call, a bool or a local holding a result: the value
        // itself moves nothing, so neither path needs it walked again.
        var f = r.f
        self._st = r.t
        self._return_value(v)
        self._run_finallys_to(0)
        self._exit(if (nul) => (MOVE_ON_NON_NULL) else => MOVE_ON_TRUE)
        self._returning = &null
        self._st        = f
        self._run_finallys_to(0)
        self._exit(if (nul) => (MOVE_ON_NULL) else => MOVE_ON_FALSE)
        self._st.dead = true
    }

    /// The function's outcome at `return v` is that of a call in `v`,
    /// whose own outcome `kind` does not settle: in a `bool` function a
    /// condition _cond splits on a call (_splittable); in a `T?` function a
    /// call of the same `T?` type, its result returned as it is.
    priv fn _forwards(self, v: *Expr?, kind: u8) -> bool {
        if self._fn == &null || v == &null {
            return false
        }

        if kind == (MOVE_ON_TRUE | MOVE_ON_FALSE) {
            return self._splittable(v)
        }

        if kind != (MOVE_ON_NULL | MOVE_ON_NON_NULL) || !self._null_tested(v) {
            return false
        }

        var *x?  = self._tu.strip_parens(v)
        var *rt? = self._canon(unwrap!(self._fn)->return_type)
        var *vt? = self._canon(unwrap!(x)->type_)
        return rt != &null && vt != &null && canon_unqual(rt) == canon_unqual(vt)
    }

    /// `e` is a condition _cond splits on a call's outcome: a call, alone
    /// or under `!`, `&&`, `||`, a postfix `?` or a comparison with `null`.
    priv fn _splittable(self, e: *Expr) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return false
        }

        if isa<Expressions::CallExpr>(x) || self._link_index(x, false) != usize::MAX {
            return true
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if u->resolved_op != &null || is_null_addr(u->operand) {
                return false
            }

            if u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                && u->op_token.kind == TokenKind::OpExclaim {
                return self._splittable(u->operand)
            }

            return u->fix == Expressions::UnaryOperatorExpr::Fix::Postfix
                && u->op_token.kind == TokenKind::OpQuestion
                && self._null_tested(u->operand)
        }

        if !isa<Expressions::BinaryOperatorExpr>(x) {
            return false
        }

        var *bo = cast<Expressions::BinaryOperatorExpr>(x)
        var k   = bo->op_token.kind
        if bo->resolved_op != &null || is_null_addr(bo->lhs) || is_null_addr(bo->rhs) {
            return false
        }

        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
            return self._splittable(bo->lhs) || self._splittable(bo->rhs)
        }

        if k != TokenKind::OpEqualEqual && k != TokenKind::OpExclaimEqual {
            return false
        }

        var *l?  = self._tu.strip_parens(bo->lhs)
        var *rr? = self._tu.strip_parens(bo->rhs)
        return (self._is_null_literal(rr) && self._null_tested(l))
            || (self._is_null_literal(l) && self._null_tested(rr))
    }

    /// The outcome a `return` of `v` is (MoveOut::when): read from a
    /// `true` / `false` literal in a `bool` function, and from a `null`
    /// literal, or a value whose type cannot be null, in a `T?` function.
    /// Any other value may be either outcome of its type.
    priv fn _return_kind(self, v: *Expr?) -> u8 {
        if self._fn == &null {
            return MOVE_ON_RETURN
        }

        var *rt? = self._canon(self._fn->return_type)
        var *x?  = self._tu.strip_parens(v)
        if rt == &null {
            return MOVE_ON_OTHER
        }

        if self._tu.is_bool(rt) {
            if x != &null && isa<BooleanLiteralExpr>(x) {
                return if (cast<BooleanLiteralExpr>(x)->value) => (MOVE_ON_TRUE)
                       else => (MOVE_ON_FALSE)
            }

            return MOVE_ON_TRUE | MOVE_ON_FALSE
        }

        if self._tu.nullable_inner(rt) != &null {
            if x != &null && isa<NullLiteralExpr>(x) {
                return if (cast<NullLiteralExpr>(x)->is_ref) => (MOVE_ON_NULL | MOVE_ON_NON_NULL)
                       else => (MOVE_ON_NULL)
            }

            var *vt? = if (x != &null) => (self._canon(x->type_)) else => &null
            if vt != &null && self._tu.nullable_inner(self._tu.as_value(vt)) == &null {
                return MOVE_ON_NON_NULL
            }

            return MOVE_ON_NULL | MOVE_ON_NON_NULL
        }

        return MOVE_ON_OTHER
    }

    /// `v` names the receiver of the method being checked, outside a closure.
    priv fn _returned_self(self, v: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(v)
        if self._closure != &null || !isa_and_present<NamedIdentExpr>(x) {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(
            cast<NamedIdentExpr>(unwrap!(x))->resolved_decl,
        )

        return p != &null && p->is_self
    }

    /// `v` names a by-reference parameter (_by_ref_param) of a MOVE type.
    priv fn _returned_ref_param(self, v: *Expr) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(
            cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(v)))->resolved_decl,
        )

        return p != &null
            && !p->is_self
            && self._by_ref_param(unwrap!(p))
            && moves_on_pass(self.sc, v->type_)
    }

    /// The value a function returns, already walked. C++ already moves a
    /// returned local or parameter, and a cast there would cost it the
    /// elision. Anything else (a field, a dereference) is a copy unless
    /// cast. `return x as T` of an x of type T is `return x`
    /// (_through_identity), elision included.
    prot fn _return_value(self, v_in: *Expr?) {
        var *v? = self._through_identity(v_in)
        // `return self` is no local C++ moves on its own: the receiver is
        // the caller's object, an lvalue C++ copies unless it is cast. A MOVE
        // receiver moves out of it, and the call leaves the caller's object
        // moved-from (_record_out). A COPY one copies. One whose category the
        // instance decides moves where it cannot copy (_dependent_transfer).
        if v != &null && !v->is_poisoned() && self._returned_self(v) {
            if moves_on_pass(self.sc, v->type_) {
                self._transfer(
                    v,
                    "out of the function",
                    if (self._fn != &null) => (self._fn->return_type) else => &null,
                )

                return
            }

            self._dependent_transfer(
                v,
                self._fn != &null && self._same_type(self._fn->return_type, v->type_),
            )
        }

        // An `@inout` or C++ `T&` parameter is no local C++ moves on its
        // own: returning a MOVE one is a transfer out of the caller's
        // object, which the call then leaves moved-from (_record_out).
        // A narrowed name isn't the bare name either: NarrowedAccessLowering
        // spells it `x.__value()`, an lvalue C++ copies unless cast.
        if !isa_and_present<NamedIdentExpr>(self._tu.strip_parens(v))
            || cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(v)))->narrowed_from != &null
            || self._returned_ref_param(unwrap!(v)) {
            self._transfer(
                v,
                "out of the function",
                if (self._fn != &null) => (self._fn->return_type) else => &null,
            )

            return
        }

        // A borrowing binder is no local C++ moves on its own: returning it
        // copies the element it borrows.
        var *bv? = dyn_cast_if_present<VariableDecl>(
            cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(v)))->resolved_decl,
        )

        if v != &null && bv != &null && (bv->borrows || bv->borrow_inst) {
            self._transfer(
                v,
                "out of the function",
                if (self._fn != &null) => (self._fn->return_type) else => &null,
            )

            return
        }

        // a const binding is no place C++'s implicit move takes: returning
        // one of a MOVE type copies it, which the type has not got, so it's
        // the same transfer _transfer refuses (SC182E) for `var w = t`
        if v != &null
            && (!v->is_poisoned())
            && moves_on_pass(self.sc, v->type_)
            && self._const_place(unwrap!(self._tu.strip_parens(v))) {
            self._transfer(
                v,
                "out of the function",
                if (self._fn != &null) => (self._fn->return_type) else => &null,
            )

            return
        }

        // A returned local or by-value parameter converted to the return
        // type (`return x` of an `M` from a `-> M?` function) is spelled as
        // the conversion, which is not the bare name C++ moves on its
        // own: the move is made explicit.
        if v != &null
            && (!v->is_poisoned())
            && moves_on_pass(self.sc, v->type_)
            && self._returned_local(self._tu.strip_parens(v))
            && self._fn != &null
            && self._fn->return_type != &null
            && !self._same_type(self._fn->return_type, v->type_) {
            self._transfer(v, "out of the function", unwrap!(self._fn)->return_type)
            return
        }

        // `return x` of the same type is C++'s implicit move. A local whose
        // other real transfers are disarmed is moved here too, so this is a
        // site of its own (LocalEnds::settle makes it one); with none, the
        // local stays a plain `T x` and the return keeps NRVO.
        if v != &null
            && (!v->is_poisoned())
            && moves_on_pass(self.sc, v->type_)
            && self._fn != &null
            && self._fn->return_type != &null
            && self._same_type(self._fn->return_type, v->type_) {
            var *rd? = cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(v)))->resolved_decl
            if rd != &null
                && (isa<VariableDecl>(rd) || self._ends.is_param(rd))
                && self._ends.is_cand(rd) {
                record_real_transfer(self.sc, v, rd)
                self._disarm_site(rd, v, true)
                self._returning = rd
            }
        }

        // `return p` of a parameter whose type an instance decides is C++'s
        // implicit move at every instance: a real transfer where the
        // parameter is a `T&&`.
        if v != &null
            && (!v->is_poisoned())
            && self._fn != &null
            && self._fn->return_type != &null
            && self._same_type(self._fn->return_type, v->type_) {
            var *dd? = cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(v)))->resolved_decl
            if dd != &null && self._ends.is_dep_param(dd) {
                self._disarm_site(dd, v, true)
                self._returning = dd
            }
        }

        // C++'s implicit move of a returned name still needs a constructor
        // that takes it, and a record whose only transfer is a `@copy` its
        // instance dropped has none (`return a` with `a: [Mv]`).
        if v != &null && (!v->is_poisoned()) && (!moves_on_pass(self.sc, v->type_)) {
            if self._mutable_copy_place(v, "out of the function", true) {
                return
            }

            var *c?  = self._tu.as_value(v->type_)
            var *rd? = self._tu.record_decl(c)
            if rd != &null && !self._tu.is_tuple(c) {
                if self._dropped_copy_place(v, c, rd, "out of the function") {
                    return
                }
            }

            // A returned local or by-value parameter is moved by C++; any
            // other name (a `const` parameter, a global) is copied. A
            // NON_TRANSFER value has neither: only a temporary is built in
            // the caller's slot, never a name.
            var *nx  = cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(v)))
            var *pd? = dyn_cast_if_present<ParamDecl>(nx->resolved_decl)
            if !self._returned_local(nx) || pd != &null && pd->is_const {
                if self._uncopyable_place(v, "out of the function") {
                    return
                }

                self._deprecated_copy_place(v, "out of the function")
            } else {
                self._unmovable(v)
            }
        }
    }
}
