/// --- The Kairo Project --------------------- Sema/Check/Move/Assign.k --- ///
///
///   MoveCheck, part: assignments and stores. `x = e` / `p.a = e`: the value
///   first (it may read x, or move it: `x = f(x)`), then that storage is whole
///   again; a whole assignment to a local that may hold no object is a
///   construction (Lifecycle.k, _remake). `v[i] = v[j]` of a MOVE element is
///   refused, a store through a setter `op []=` is a call, and a compound
///   assignment through a user `op +=` takes its operands as arguments.
///
///   \par Boundary
///     Called by Exprs.k. Writes `_assigning`, `_remake_seen`, `_st` and the
///     spoils of `_ends`; the value goes through Transfers.k or Args.k.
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

import AST::ExprFacts::{
    setter_store_target,
    subscript_of,
}
import AST::Node::Base::Expr
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Check::Move::Args
import Sema::Check::Move::Calls
import Sema::Check::Move::Closures
import Sema::Check::Move::Copies
import Sema::Check::Move::Lifecycle
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Reads
import Sema::Check::Move::Report
import Sema::Check::Move::Transfers
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    /// An assignment `e`: `x = v` or `p.a = v` makes that storage whole
    /// again after the value is walked (and maybe built in place,
    /// _remake); a store into an element or through a setter `op []=`
    /// is a transfer or a pass; a compound assignment through a user
    /// `op +=` is a call taking its operands.
    prot fn _assign(self, e: *Expr) -> *Expr? {
        var *asn = cast<Expressions::AssignOperatorExpr>(e)
        // `x = e` / `p.a = e`: the value first (it may read x, or move
        // it: `x = f(x)`), then that storage is whole again.
        if asn->op_token.kind == TokenKind::OpEqual
            && !is_null_addr(asn->lhs)
            && !is_null_addr(asn->rhs) {
            var pl = self._place(asn->lhs)
            if pl.d != &null && pl.whole && !pl.elem {
                // A store through a pointer reads the pointer.
                if pl.has_ptr {
                    self._read_part(
                        unwrap!(pl.name),
                        pl.d,
                        pl.ptr_path,
                        pl.ptr_shown,
                    )
                }

                // The first visit of this run forgets an earlier
                // check's states.
                if self._remake_seen.count(asn as usize as u64) == 0 {
                    self._remake_seen.insert(asn as usize as u64)
                    asn->remake = 0
                }

                var visits = self._ends.visits_of(pl.d)
                var hands  = self._hand_log_e.size()
                var before = self._ends.clock
                // before the value is walked: braces leaving a field unset
                // in a local's storage are its to follow (_mark_unset)
                var unset = self._assign_unset_parts(pl, asn->rhs)
                self.dispatch_expr(asn->rhs)
                // `x = f(x)`: the call's result is built in `x`'s
                // storage where the assignment constructs it
                // (AssignOperatorExpr::remake), which is the object
                // an argument that handed `x` over still names.
                if pl.path.size() == 0 {
                    self._unhand(pl.d, hands)
                }

                self._assigning = asn
                self._transfer(
                    asn->rhs,
                    f"into '{self._spelled(asn->lhs)}'",
                    asn->lhs->type_,
                )

                self._assigning = &null
                // `x = x`, or a value that may be `x` itself: built
                // in place it would be built from its own storage.
                // Only a function's result is a new object for
                // certain; `T(x)` is the move constructor run on
                // the storage it reads (guaranteed elision).
                if self._ends.visits_of(pl.d) != visits && pl.path.size() == 0 {
                    var *rx? = self._tu.strip_parens(asn->rhs)
                    if rx == &null
                        || !isa<Expressions::CallExpr>(rx)
                        || cast<Expressions::CallExpr>(rx)->ctor_decl != &null
                        || rx->value_category != Expr::ValueCategory::RValue {
                        self._ends.spoil(pl.d)
                    }
                }

                // Moved by an operand of a list still being
                // walked: this assignment may run ahead of that
                // move, on the live object (_list_mark).
                if pl.path.size() == 0 && self._ends.moved_between(pl.d, self._list_mark, before) {
                    self._ends.spoil(pl.d)
                }

                // `a.id = 4` after `var b = a`: a store into a part of
                // moved-from storage uses it; only a whole new value
                // revives it. Reported as a read of that place, and the
                // binding stays moved: clearing would re-arm its report.
                if pl.path.size() > 0
                    && !pl.has_ptr
                    && !self._st.dead
                    && self._st.enclosing_of(pl.d, pl.path) != usize::MAX {
                    self._read_part(unwrap!(pl.name), pl.d, pl.path, pl.shown)
                    return e
                }

                // A store into a part of a local moved (or maybe
                // moved) whole puts a live value into the moved-from
                // object: only its destructor can release it.
                if pl.path.size() > 0
                    && !self._st.dead
                    && self._ends.is_cand(pl.d)
                    && (self._st.is_disarmed(pl.d) || self._st.index_of(pl.d, "") != usize::MAX) {
                    self._ends.spoil(pl.d)
                }

                // A whole assignment, or a store into a moved part
                // or into what holds one, builds a value the
                // field-by-field destruction would leave out.
                if self._ends.is_pcand(pl.d)
                    && (pl.path.size() == 0 || self._st.overlap_of(pl.d, pl.path) != usize::MAX) {
                    self._ends.spoil_parts(pl.d)
                }

                var moved = self._move_remake_state(pl)
                self._st.clear(pl.d, pl.path)
                self._mark_unset(unwrap!(pl.d), unset, asn->rhs->range)
                if pl.path.size() == 0 {
                    self._hold_move_fn(unwrap!(pl.d), asn->rhs)
                }

                if self._remake(asn, pl, moved) {
                    return e
                }

                // A store into a part of a finalized or unbuilt
                // local runs on storage with no object.
                var fi = self._st.empty_at(pl.d)
                if fi != usize::MAX
                    && !self._st.dead
                    && !self._st.was_reported(pl.d)
                    && !unwrap!(pl.name)->is_poisoned() {
                    self._st.reported.push(pl.d)
                    self._empty_use(unwrap!(pl.name), self._st.moved[fi])
                }

                return e
            }

            self.dispatch_expr(asn->lhs)
            self.dispatch_expr(asn->rhs)
            // `v[i] = v[j]` of a MOVE element would move out of an
            // element into another one. Whether a move out of
            // `x[i]` is allowed is not decided, and clang rejected
            // this shape before SequenceLowering's statement form
            // stopped copying the store's result, so it is
            // refused rather than becoming a silent move.
            if self._is_element(asn->lhs)
                && self._is_element(asn->rhs)
                && moves_on_pass(self.sc, asn->rhs->type_)
                && !asn->rhs->is_poisoned() {
                self._no_copy(
                    asn->rhs,
                    f"'{self._spelled(asn->rhs)}' is an element of a container, and moving an element out into another element is not supported; swap them, or move through a local",
                )

                return e
            }

            // `m[k] = v` through the setter form of `op []=` is a
            // call: the value is passed as its parameter takes it.
            var *vp? = self._setter_value_param(asn)
            if vp != &null {
                var *sx? = setter_store_target(asn)
                self._pass(
                    asn->rhs,
                    vp,
                    vp->mode,
                    cast<FunctionDecl>(unwrap!(unwrap!(sx)->resolved_op)),
                    unwrap!(sx)->base->type_,
                )

                return e
            }

            self._assigning = asn
            self._transfer(asn->rhs, f"into '{self._spelled(asn->lhs)}'")

            self._assigning = &null
            return e
        }

        // `acc += s` through a user `op +=` is a call taking `s`.
        var *cout? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(self, e)

        if asn->resolved_op != &null {
            self._operator_operands(
                asn->resolved_op,
                asn->op_via_free,
                asn->lhs,
                asn->rhs,
            )
        }

        return cout
    }

    /// The value parameter of the setter (`op []=` with no return type) the
    /// plain `=` `asn` stores through, or null: its last parameter.
    priv fn _setter_value_param(self, asn: *Expressions::AssignOperatorExpr) -> *ParamDecl? {
        var *sx? = setter_store_target(asn)
        if sx == &null {
            return &null
        }

        var *f               = cast<FunctionDecl>(unwrap!(sx->resolved_op))
        var out: *ParamDecl? = null
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && !f->params[i]->is_self {
                out = f->params[i]
            }
        }

        return out
    }

    /// `e` is an element reached through a user or library `op []`
    /// (`v[i]` of a `[T]` or a class, `unsafe v[i]`), parens aside. A
    /// builtin array's or a pointer's subscript is not one: `arr[0] =
    /// arr[1]` compiles as a move, and is not refused here, like every
    /// other such move.
    priv fn _is_element(self, e: *Expr) -> bool {
        var *s? = subscript_of(e)
        return s != &null && s->resolved_op != &null
    }
}
