/// --- The Kairo Project ---------------------- Sema/Check/Move/Conds.k --- ///
///
///   MoveCheck, part: conditions and a call's outcomes. A call that is a
///   condition (of an `if`, an `else if`, a `while` or a C-style `for`, alone
///   or under `!`, `&&`, `||`, a postfix `?`, or `== null` / `!= null`) marks
///   each branch with the outcomes that reach it (_cond). A local initialised
///   from a call (`var ok = q.push(&t)`) holds the call's outcome (CondLink):
///   its marks stand on every outcome until a test of the local, which splits
///   them as a test of the call would, as long as nothing else has used the
///   local or moved the part. A call anywhere else, its result passed on, marks
///   what any return leaves (_apply).
///
///   \par Boundary
///     Called by Flow.k, Stmts.k, Patterns.k (a `where` guard), Returns.k,
///     Inits.k (_link_target), Calls.k (_link_from, _apply) and Panics.k
///     (_apply). Writes `_split*`, `_link*` and `_st`.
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
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    MOVE_ON_FALSE,
    MOVE_ON_NON_NULL,
    MOVE_ON_NULL,
    MOVE_ON_PANIC,
    MOVE_ON_RETURN,
    MOVE_ON_TRUE,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    NamedIdentExpr,
    NullLiteralExpr,
}
import Sema::Check::Move::Frames::{
    CallMarks,
    CondStates,
}
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Reads
import Sema::Check::Move::State::{
    CondLink,
    move_join,
    same_range,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// `e` is what a test against null splits on (_cond): a call, or a
    /// local holding a `T?` call's link.
    prot fn _null_tested(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        return x != &null
            && (isa<Expressions::CallExpr>(x) || self._link_index(x, true) != usize::MAX)
    }

    /// `v`, a `T?` value _null_tested splits on, walked as the value
    /// returned: its state when it is not null, and when it is.
    prot fn _null_cond(self, v: *Expr?) -> CondStates {
        return self._null_split(
            v,
            MOVE_ON_RETURN & ~MOVE_ON_NULL,
            MOVE_ON_RETURN & ~MOVE_ON_NON_NULL,
        )
    }

    /// Marks each part of `cm` that is moved-from on an outcome in `on`
    /// (MOVE_ON_* bits): the outcomes that reach the current path. The note
    /// names the outcome when only one of them moves it.
    prot fn _apply(self, const cm: CallMarks, on: u8) {
        if self._st.dead {
            return
        }

        for var i: usize = 0; i < cm.parts.size(); ++i {
            var hit = cm.when[i] & on
            if hit == 0 {
                continue
            }

            var mp = cm.parts[i].copy()
            if hit == MOVE_ON_TRUE {
                mp.how += ", when it returns true"
            } else if hit == MOVE_ON_FALSE {
                mp.how += ", when it returns false"
            } else if hit == MOVE_ON_NULL {
                mp.how += ", when it returns null"
            } else if hit == MOVE_ON_NON_NULL {
                mp.how += ", when it does not return null"
            } else if hit == MOVE_ON_PANIC {
                mp.how += ", when it panics"
                mp.via_text = "it is moved here, and not assigned again before the body panics"
            }

            self._mark_part(mp)
        }
    }

    /// The call initialising `n` when a later test of `n` can stand for
    /// a test of the call: a local of the body, the call its whole
    /// initializer, of type `bool` or `T?`, and the local declared with
    /// that type or none.
    prot fn _link_target(self, n: *VariableDecl) -> *Expressions::CallExpr? {
        if n->init == &null || n->is_static() || self._blocks.is_empty() {
            return &null
        }

        var *x? = self._tu.strip_parens(n->init)
        if x == &null || !isa<Expressions::CallExpr>(x) || x->type_ == &null {
            return &null
        }

        var *t? = canon_unqual(self._tu.as_value(self._canon(x->type_)))
        if t == &null || (!self._tu.is_bool(t) && self._tu.nullable_inner(t) == &null) {
            return &null
        }

        if n->type_ != &null {
            var *dt? = canon_unqual(self._tu.as_value(self._canon(n->type_)))

            if dt != t {
                return &null
            }
        }

        return cast<Expressions::CallExpr>(x)
    }

    /// The call `n` initialises the local being declared (_link_target):
    /// what it marks on every outcome, of what was whole before it, is
    /// kept for the local's link.
    prot fn _link_from(self, n: *Expressions::CallExpr, const cm: CallMarks) {
        var l = CondLink()
        l.site = n->range
        if n->type_ != &null {
            var *t? = canon_unqual(self._tu.as_value(self._canon(n->type_)))

            l.nul = t != &null && self._tu.nullable_inner(t) != &null
        }

        for var i: usize = 0; i < cm.parts.size(); ++i {
            if (cm.when[i] & MOVE_ON_RETURN) == 0
                || self._st.index_of(cm.parts[i].d, cm.parts[i].path) != usize::MAX
                || l.holds(cm.parts[i].d, cm.parts[i].path) {
                continue
            }

            l.parts.push(cm.parts[i].copy())
            l.when.push(cm.when[i])
        }

        self._link     = l
        self._link_got = n
    }

    /// Walks the condition `e` and returns the state on each of its
    /// outcomes. A call that is the condition, or its operand under `!`,
    /// `&&`, `||`, a postfix `?` or a comparison with `null`, marks what
    /// its callee leaves moved-from only on the branch whose outcomes move
    /// it (MoveOut::when). Any other condition is one state for both.
    prot fn _cond(self, e: *Expr?) -> CondStates {
        var *x? = self._tu.strip_parens(e)
        var r   = CondStates{}
        if x == &null {
            r.t = self._st.copy()
            r.f = self._st.copy()
            return r
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if u->resolved_op == &null && !is_null_addr(u->operand) {
                if u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                    && u->op_token.kind == TokenKind::OpExclaim {
                    var inner = self._cond(u->operand)
                    r.t     = inner.f
                    r.f     = inner.t
                    r.split = inner.split
                    return r
                }

                if u->fix == Expressions::UnaryOperatorExpr::Fix::Postfix
                    && u->op_token.kind == TokenKind::OpQuestion
                    && self._null_tested(u->operand) {
                    return self._null_split(
                        u->operand,
                        MOVE_ON_RETURN & ~MOVE_ON_NULL,
                        MOVE_ON_RETURN & ~MOVE_ON_NON_NULL,
                    )
                }
            }
        }

        if isa<Expressions::BinaryOperatorExpr>(x) {
            var *bo = cast<Expressions::BinaryOperatorExpr>(x)
            var k   = bo->op_token.kind
            if bo->resolved_op == &null && !is_null_addr(bo->lhs) && !is_null_addr(bo->rhs) {
                if k == TokenKind::OpAmpAmp {
                    var a = self._cond(bo->lhs)
                    self._st = a.t
                    var b = self._cond(bo->rhs)
                    r.t     = b.t
                    r.f     = move_join(a.f, b.f)
                    r.split = a.split || b.split
                    return r
                }

                if k == TokenKind::OpPipePipe {
                    var a = self._cond(bo->lhs)
                    self._st = a.f
                    var b = self._cond(bo->rhs)
                    r.t     = move_join(a.t, b.t)
                    r.f     = b.f
                    r.split = a.split || b.split
                    return r
                }

                if k == TokenKind::OpEqualEqual || k == TokenKind::OpExclaimEqual {
                    var *l?         = self._tu.strip_parens(bo->lhs)
                    var *rr?        = self._tu.strip_parens(bo->rhs)
                    var c:   *Expr? = null
                    if self._is_null_literal(rr) && self._null_tested(l) {
                        c = l
                    } else if self._is_null_literal(l) && self._null_tested(rr) {
                        c = rr
                    }

                    if c != &null {
                        var nul = MOVE_ON_RETURN & ~MOVE_ON_NON_NULL
                        var val = MOVE_ON_RETURN & ~MOVE_ON_NULL
                        if k == TokenKind::OpEqualEqual {
                            return self._null_split(c, nul, val)
                        }

                        return self._null_split(c, val, nul)
                    }
                }
            }
        }

        if isa<Expressions::CallExpr>(x) {
            return self._split_call(
                cast<Expressions::CallExpr>(x),
                MOVE_ON_RETURN & ~MOVE_ON_FALSE,
                MOVE_ON_RETURN & ~MOVE_ON_TRUE,
            )
        }

        var li = self._link_index(x, false)
        if li != usize::MAX {
            return self._link_cond(
                cast<NamedIdentExpr>(x),
                li,
                MOVE_ON_RETURN & ~MOVE_ON_FALSE,
                MOVE_ON_RETURN & ~MOVE_ON_TRUE,
            )
        }

        self.dispatch_expr(x)
        r.t = self._st.copy()
        r.f = self._st.copy()
        return r
    }

    /// The index of `e`'s link (CondLink) when `e` names a local that
    /// holds one of the kind `nul`; usize(-1) otherwise.
    prot fn _link_index(self, e: *Expr?, nul: bool) -> usize {
        var *x? = self._tu.strip_parens(e)
        if x == &null || !isa<NamedIdentExpr>(x) {
            return usize::MAX
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        if d == &null {
            return usize::MAX
        }

        var i = self._st.link_of(d)
        if i == usize::MAX || self._st.links[i].nul != nul {
            return usize::MAX
        }

        return i
    }

    /// The local `n`, holding link `li`, is tested: what its call marked
    /// is taken back and marked again on each branch by the outcomes that
    /// reach it (`on_t`, `on_f`), as _split_call marks a call's. A part
    /// marked since by anything else keeps that mark on both. The link
    /// stays: the test changes neither the local nor the parts.
    priv fn _link_cond(self, n: *NamedIdentExpr, li: usize, on_t: u8, on_f: u8) -> CondStates {
        var link = self._st.links[li].copy()
        self._read(n)
        var r    = CondStates{}
        var cm   = CallMarks{}
        var base = self._st.copy()
        for var k: usize = 0; k < link.parts.size(); ++k {
            var i = base.index_of(link.parts[k].d, link.parts[k].path)
            if i == usize::MAX || !same_range(base.moved[i].at, link.site) {
                continue
            }

            base.moved.remove(i)
            cm.parts.push(link.parts[k].copy())
            cm.when.push(link.when[k])
        }

        base.links.push(link.copy())
        self._st = base.copy()
        self._apply(cm, on_t)
        r.t      = self._st.copy()
        self._st = base.copy()
        self._apply(cm, on_f)
        r.f      = self._st.copy()
        self._st = base
        r.split  = cm.parts.size() > 0
        return r
    }

    /// `e`, a call or a local holding a `T?` call's link (_null_tested),
    /// tested against null: `on_t` and `on_f` are the returns that make
    /// the test true and false.
    priv fn _null_split(self, e: *Expr?, on_t: u8, on_f: u8) -> CondStates {
        var *x? = self._tu.strip_parens(e)
        if isa_and_present<Expressions::CallExpr>(x) {
            return self._split_call(cast<Expressions::CallExpr>(unwrap!(x)), on_t, on_f)
        }

        return self._link_cond(
            cast<NamedIdentExpr>(unwrap!(x)),
            self._link_index(x, true),
            on_t,
            on_f,
        )
    }

    /// The call `c` is a condition: `on_t` and `on_f` are the returns
    /// that make it true and false.
    priv fn _split_call(self, c: *Expressions::CallExpr, on_t: u8, on_f: u8) -> CondStates {
        var r = CondStates{}
        self._split_req  = true
        self._split_done = false
        self.dispatch_expr(c)
        self._split_req = false
        if !self._split_done {
            r.t = self._st.copy()
            r.f = self._st.copy()
            return r
        }

        self._split_done = false
        var cm   = self._split.copy()
        var base = self._st.copy()
        self._apply(cm, on_t)
        r.t      = self._st.copy()
        self._st = base.copy()
        self._apply(cm, on_f)
        r.f      = self._st.copy()
        self._st = base
        r.split  = true
        return r
    }

    prot fn _is_null_literal(self, e: *Expr?) -> bool {
        return e != &null && isa<NullLiteralExpr>(e) && !cast<NullLiteralExpr>(e)->is_ref
    }
}
