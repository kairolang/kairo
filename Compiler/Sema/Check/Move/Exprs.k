/// --- The Kairo Project ---------------------- Sema/Check/Move/Exprs.k --- ///
///
///   MoveCheck, part: the expression walk (_walk_expr, the class's
///   dispatch_expr). A name or a place is a read (Reads.k), an assignment a
///   store (Assign.k), `&&` / `||` and `??` run their right operand on one
///   path, a user operator's operands are its arguments (Args.k, Operands.k), a
///   pack expansion is pending (Pending.k), a call is Calls.k's, and if, match
///   and `try` fork the path. A statement expression yields its last
///   expression like an arm (Flow.k, _if_arm). An operand that is never
///   evaluated (`typeof e`, the operand of `spawn` / `thread`) moves nothing.
///
///   \par Boundary
///     Writes `_uneval`, `_ret_expr` (cleared when the expression body is met),
///     `_se_tail` (likewise) and `_st` at the joins it makes itself. Everything
///     else goes through the part that owns it.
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

import AST::ExprFacts::stmt_expr_value
import AST::Kind::ExprKind::ExprKind
import AST::LangItems::FormatKind
import AST::Node::Base::Expr
import AST::Node::Casting::cast
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Check::Move::Args
import Sema::Check::Move::Assign
import Sema::Check::Move::Calls
import Sema::Check::Move::Flow
import Sema::Check::Move::Frames::TryFrame
import Sema::Check::Move::Lifecycle
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Operands
import Sema::Check::Move::Panics
import Sema::Check::Move::Patterns
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Reads
import Sema::Check::Move::Returns
import Sema::Check::Move::State::move_join
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend MoveCheck {
    prot fn _walk_expr(self, en: *Expr?) -> *Expr? {
        if en == null {
            return null
        }

        var e: *Expr = en

        if self.stop {
            return e
        }

        if e == self._ret_expr {
            self._ret_expr = &null
            self._return(e)
            return e
        }

        // The value a statement expression yields is read after the rest of
        // its block has run, and before the block's locals end.
        if e == self._se_tail {
            self._se_tail = &null
            var *out? = self._walk_expr(e)
            self._if_arm(e, "statement")
            return out
        }

        // `sizeof e` / `alignof e` read only the operand's type: a moved
        // value still has one.
        if e->kind == ExprKind::SizeOfExpr || e->kind == ExprKind::AlignOfExpr {
            return e
        }

        // `typeof e` is not evaluated; `spawn` / `thread` run their operand
        // elsewhere, after this path may have left the local's scope.
        if e->kind == ExprKind::TypeOfExpr
            || e->kind == ExprKind::SpawnExpr
            || e->kind == ExprKind::ThreadExpr {
            self._uneval += 1
            var before = self._st.copy()
            if e->kind == ExprKind::TypeOfExpr {
                self._st.dead_defaults.clear() // only the type is asked for
            }

            var *uo? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(self, e)

            // The operand is read, but never run: no move in it happens.
            if e->kind == ExprKind::TypeOfExpr {
                self._st = before
            }

            self._uneval -= 1
            return uo
        }

        match e->kind {
            case ExprKind::NamedIdentExpr {
                self._read(cast<NamedIdentExpr>(e))
                return RecursiveASTVisitor<MoveCheck>::dispatch_expr(self, e)
            } case ExprKind::ChainExpr {
                // `p.a.b` reads the part `a.b` of `p`, not all of it: a moved
                // `p.c` leaves it readable. The root is checked here and not
                // walked again, or it would read as the whole binding. A
                // place without a subscript is names, type arguments and
                // dereferences, which read nothing else; one with a
                // subscript is walked, and reads its container and index.
                self._safe_access_copy(cast<ChainExpr>(e))
                if !self._read_place(e) {
                    var *saved_ip? = self._in_place
                    var *fb?       = self._field_read_base(cast<ChainExpr>(e))
                    if fb != &null {
                        self._in_place = fb
                    }

                    var *out? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                        self,
                        e,
                    )

                    self._in_place = saved_ip
                    return out
                }

                return e
            } case ExprKind::AssignOperatorExpr {
                return self._assign(e)
            } case ExprKind::BinaryOperatorExpr {
                var *bo = cast<Expressions::BinaryOperatorExpr>(e)
                var k   = bo->op_token.kind
                if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
                    // The right operand runs on one path only.
                    if !is_null_addr(bo->lhs) {
                        self.dispatch_expr(bo->lhs)
                    }

                    var before = self._st.copy()
                    if !is_null_addr(bo->rhs) {
                        self.dispatch_expr(bo->rhs)
                    }

                    self._st = move_join(before, self._st)
                    return e
                }

                // `x ?? y` runs `y` only when `x` is null: a move in it, or
                // a `-> !` call that ends the path, is on that path alone.
                if k == TokenKind::OpQuestionQuestion && bo->resolved_op == &null {
                    var borrows = self._coalesce_borrows(bo)
                    self._in_place = &null
                    if !is_null_addr(bo->lhs) {
                        var *saved_bl? = self._borrowed_lhs
                        if borrows {
                            self._borrowed_lhs = self._tu.strip_parens(bo->lhs)
                        }

                        self.dispatch_expr(bo->lhs)
                        self._borrowed_lhs = saved_bl
                    }

                    // The fallback is moved into the result on its own
                    // path too, unless the result is read in place: then
                    // so is the fallback (`(a ?? b ?? c).size()`).
                    var before = self._st.copy()
                    if !is_null_addr(bo->rhs) {
                        if borrows {
                            self._in_place = self._tu.strip_parens(bo->rhs)
                        }

                        self.dispatch_expr(bo->rhs)
                        self._in_place = &null
                    }

                    if !borrows {
                        self._coalesce_fallback(bo)
                    }

                    self._st = move_join(before, self._st)
                    if !borrows {
                        self._coalesce_operand(bo)
                    }

                    return e
                }

                var *out? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                    self,
                    e,
                )

                if bo->resolved_op != &null {
                    self._derived_operand(bo)
                    self._operator_operands(
                        bo->resolved_op,
                        bo->op_via_free,
                        bo->lhs,
                        bo->rhs,
                    )
                }

                return out
            } case ExprKind::UnaryOperatorExpr {
                var *u = cast<Expressions::UnaryOperatorExpr>(e)
                if u->op_token.kind == TokenKind::OpAmp && !is_null_addr(u->operand) {
                    self._mark_addr(u->operand)
                }

                // `*p` reads what `p` points at, not `p`.
                if self._is_deref(u) && self._read_place(e) {
                    return e
                }

                var *uout? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                    self,
                    e,
                )

                self._operator_panics(u->resolved_op)
                return uout
            } case ExprKind::TypeCastExpr {
                var *tout? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                    self,
                    e,
                )

                var *tc = cast<Expressions::TypeCastExpr>(e)
                self._operator_panics(tc->resolved_op)

                self._cast_operand(tc)
                return tout
            } case ExprKind::SubscriptExpr {
                var *sx = cast<Expressions::SubscriptExpr>(e)
                var *out? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                    self,
                    e,
                )

                if sx->resolved_op != &null {
                    self._operator_operands(
                        sx->resolved_op,
                        sx->op_via_free,
                        sx->base,
                        sx->index,
                    )
                }

                return out
            } case ExprKind::PackExpansionExpr {
                var *out? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                    self,
                    e,
                )

                self._pend_pack(e)
                return out
            } case ExprKind::CallExpr {
                var *ce = cast<Expressions::CallExpr>(e)
                if ce->finalize != Expressions::FinalizeKind::None {
                    self._finally_call(ce)
                    return e
                }

                self._unset_whole_use(ce)
                self._call(ce)
                return e
            } case ExprKind::StmtExpr {
                var *saved? = self._se_tail
                self._se_tail = &null
                if self._discarded != e {
                    var *v? = stmt_expr_value(
                        cast<Expressions::StmtExpr>(e),
                        false,
                    )

                    if v != &null {
                        self._se_tail = unwrap!(v)->expr
                    }
                }

                var *out? = RecursiveASTVisitor<MoveCheck>::dispatch_expr(
                    self,
                    e,
                )

                self._se_tail = saved
                return out
            } case ExprKind::IfExpr {
                self._if_expr(cast<Expressions::IfExpr>(e))
                return e
            } case ExprKind::MatchExpr {
                var *m = cast<Expressions::MatchExpr>(e)
                if m->scrutinee != &null {
                    self._walk_scrutinee(unwrap!(m->scrutinee))
                }

                self._match_arms(&m->cases, m->scrutinee, self._discarded != e)

                return e
            } case ExprKind::TryCatchExpr {
                var *t     = cast<Expressions::TryCatchExpr>(e)
                var before = self._st.copy()
                var frame  = TryFrame()
                frame.block_depth = self._blocks.size()
                for var i: usize = 0; i < t->catch_arms.size(); ++i {
                    var *arm = t->catch_arms.get(i)
                    self._arm_of(&frame, arm->is_cxx, arm->filter, arm->decl)
                }

                var cxx = frame.cxx_arm
                self._tries.push(frame)
                if !is_null_addr(t->try_expr) {
                    self.dispatch_expr(t->try_expr)
                }

                var met = self._tries[self._tries.size() - 1].copy()
                self._tries.pop()
                var after_try = self._st.copy()
                var acc       = after_try.copy()
                // an arm that leaves is not in `acc`, and has still reported
                var walked = after_try.copy()
                for var i: usize = 0; i < t->catch_arms.size(); ++i {
                    var *arm = t->catch_arms.get(i)
                    self._st = self._arm_entry_of(
                        before,
                        after_try,
                        met,
                        walked,
                        cxx,
                        i,
                    )

                    if arm->body != &null {
                        self.dispatch_expr(arm->body)
                    }

                    walked.add_reported(self._st)
                    acc = move_join(acc, self._st)
                }

                self._st = acc
                return e
            } case ExprKind::StringLiteralExpr {
                // A `string` hole of an f-string is read where it is
                // (FStringLowering binds it by reference), in source order.
                var *sl = cast<StringLiteralExpr>(e)
                for var i: usize = 0; i < sl->parts.size(); ++i {
                    if self.stop {
                        break
                    }

                    var *part      = *sl->parts.get(i)
                    var *saved_ip? = self._in_place
                    if i < sl->fmt_holes.size() {
                        var *h = sl->fmt_holes.get(i)
                        if h->kind == FormatKind::String && h->conv == &null && !h->deferred {
                            self._in_place = self._tu.strip_parens(part)
                        }
                    }

                    self.dispatch_expr(part)
                    self._in_place = saved_ip
                }

                return e
            } default {
                return RecursiveASTVisitor<MoveCheck>::dispatch_expr(self, e)
            }
        }
    }
}
