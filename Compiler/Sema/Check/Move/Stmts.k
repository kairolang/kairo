/// --- The Kairo Project ---------------------- Sema/Check/Move/Stmts.k --- ///
///
///   MoveCheck, part: the statement walk (_walk_stmt, the class's
///   dispatch_stmt). Blocks open and close their finally lists and locals; a
///   DeclStmt gets its LocalEnds row (Disarm.k); a `finally` is recorded, not
///   walked; if, loops, match and `try` fork the path (Flow.k, Patterns.k,
///   Panics.k); return, break, continue and panic end it.
///
///   \par Boundary
///     Writes the block stacks (`_blocks`, `_block_locals`, `_open`), the label
///     being entered, the `for` binders' iterated bindings (`_for_bind`,
///     `_for_over`) and `_st` at a jump. Everything else goes through the part
///     that owns it.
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

import AST::Kind::StmtKind::StmtKind
import AST::Node::Base::Stmt
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    MOVE_ON_OTHER,
    MOVE_ON_RETURN,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Sema::Check::Move::Binders
import Sema::Check::Move::Conds
import Sema::Check::Move::Disarm
import Sema::Check::Move::Exits
import Sema::Check::Move::Flow
import Sema::Check::Move::Frames::TryFrame
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Panics
import Sema::Check::Move::Patterns
import Sema::Check::Move::Returns
import Sema::Check::Move::State::move_join
import Support::NullAddr::is_null_addr

extend MoveCheck {
    prot fn _walk_stmt(self, sn: *Stmt?) -> *Stmt? {
        if sn == null {
            return null
        }

        var s: *Stmt = sn

        if self.stop {
            return s
        }

        // A match whose value is discarded is lowered as the statement
        // form: its arms' values go nowhere (_match_case). A statement
        // expression's last expression is no value there either.
        if isa<Statements::ExpressionStmt>(s) {
            var *ex? = self._tu.strip_parens(
                cast<Statements::ExpressionStmt>(s)->expr,
            )

            if ex != &null && (isa<Expressions::MatchExpr>(ex) || isa<Expressions::StmtExpr>(ex)) {
                self._discarded = ex
            }
        }

        match s->kind {
            case StmtKind::CompoundStmt {
                var *n = cast<Statements::CompoundStmt>(s)
                self._blocks.push([])
                self._block_locals.push([])
                self._block_ids.push(self._next_block_id)
                self._next_block_id += 1
                self._open.push(n)

                for var i: usize = 0; i < n->body.size(); ++i {
                    if self.stop {
                        break
                    }

                    self.dispatch_stmt(n->body[i])
                }

                // Fallthrough off the end: the block's bodies run here. A
                // dead path left the block through a jump that ran them.
                if !self._st.dead {
                    self._run_block_finallys(self._blocks.size() - 1)
                }

                self._blocks.pop()
                self._block_locals.pop()
                self._block_ids.pop()
                self._open.pop()
                return s
            } case StmtKind::DeclStmt {
                // A local of the innermost open block: its scope is the
                // block's rest, left by every exit of the block.
                var *ds  = cast<Statements::DeclStmt>(s)
                var *vd? = dyn_cast<VariableDecl>(ds->decl)
                if vd != &null && !vd->is_static() && !self._block_locals.is_empty() {
                    self._block_locals[self._block_locals.size() - 1].push(vd)
                    self._local_block[vd as usize as u64] = self._block_ids[self._block_ids.size() - 1]
                    self._declare_local(vd)
                }

                return RecursiveASTVisitor<MoveCheck>::dispatch_stmt(self, s)
            } case StmtKind::FinallyStmt {
                // Recorded, not walked: the body runs when its block is left
                // (_run_block_finallys), never at its statement.
                if self._blocks.is_empty() {
                    kairo::std::ice_fail("MoveCheck: `finally` outside a block")
                }

                self._fin_clear.erase(s as usize as u64)
                self._blocks[self._blocks.size() - 1].push(
                    cast<Statements::FinallyStmt>(s),
                )

                return s
            } case StmtKind::ConditionalStmt {
                // The then block runs on the condition's true state, the
                // else (or the fallthrough) on its false state.
                var *n = cast<Statements::ConditionalStmt>(s)
                if n->is_eval {
                    self._eval_if += 1
                }

                var r = self._cond(n->cond)
                self._st = r.t
                self._traverse_block(n->then_)
                var taken = self._st.copy()
                self._st = r.f
                if n->else_ != &null {
                    self.dispatch_stmt(n->else_)
                }

                self._st = move_join(taken, self._st)
                if n->is_eval {
                    self._eval_if -= 1
                }

                return s
            } case StmtKind::WhileLoopStmt {
                var *n = cast<Statements::WhileLoopStmt>(s)
                self._loop(
                    n->cond,
                    n->body,
                    &null,
                    !self._is_true_literal(n->cond),
                    &null,
                )

                return s
            } case StmtKind::LoopStmt {
                var *n = cast<Statements::LoopStmt>(s)
                self._loop(&null, n->body, &null, false, &null)
                return s
            } case StmtKind::RangedForStmt {
                var *n = cast<Statements::RangedForStmt>(s)
                if n->iterable != &null {
                    self.dispatch_expr(n->iterable)
                    // An element's address is an address into what is iterated.
                    var *it? = self._tu.strip_parens(n->iterable)
                    if it != &null
                        && isa<NamedIdentExpr>(it)
                        && cast<NamedIdentExpr>(it)->resolved_decl != &null {
                        for var i: usize = 0; i < n->bindings.size(); ++i {
                            var *bd? = n->bindings.get(i)->decl
                            if bd == &null {
                                continue
                            }

                            self._for_bind.push(bd)
                            self._for_over.push(
                                cast<NamedIdentExpr>(it)->resolved_decl,
                            )
                        }
                    }
                }

                self._for_binder_copies(n)
                self._loop(&null, n->body, &null, true, n)
                return s
            } case StmtKind::IndexedForStmt {
                var *n = cast<Statements::IndexedForStmt>(s)
                if n->init != &null {
                    self._for_init = true
                    self.dispatch_stmt(n->init)
                    self._for_init = false
                }

                self._loop(
                    n->cond,
                    n->body,
                    n->update,
                    !is_null_addr(n->cond) && !self._is_true_literal(n->cond),
                    &null,
                )

                return s
            } case StmtKind::MatchStmt {
                var *n = cast<Statements::MatchStmt>(s)
                if !is_null_addr(n->scrutinee) {
                    self._walk_scrutinee(n->scrutinee)
                }

                self._match_arms(&n->cases, n->scrutinee, false)
                return s
            } case StmtKind::TryCatchStmt {
                var *n     = cast<Statements::TryCatchStmt>(s)
                var before = self._st.copy()
                var frame  = TryFrame()
                frame.block_depth = self._blocks.size()
                for var i: usize = 0; i < n->arms.size(); ++i {
                    var *arm = n->arms.get(i)
                    self._arm_of(&frame, arm->is_cxx, arm->filter, arm->decl)
                }

                var cxx = frame.cxx_arm
                self._tries.push(frame)
                self._traverse_block(n->try_body)
                var met = self._tries[self._tries.size() - 1].copy()
                self._tries.pop()
                var after_try = self._st.copy()
                var acc       = after_try.copy()
                // an arm that leaves is not in `acc`, and has still reported
                var walked = after_try.copy()
                for var i: usize = 0; i < n->arms.size(); ++i {
                    var *arm = n->arms.get(i)
                    self._st = self._arm_entry_of(
                        before,
                        after_try,
                        met,
                        walked,
                        cxx,
                        i,
                    )

                    if arm->body != &null {
                        self.dispatch_stmt(arm->body)
                    }

                    walked.add_reported(self._st)
                    acc = move_join(acc, self._st)
                }

                self._st = acc
                return s
            } case StmtKind::ReturnStmt {
                var *n = cast<Statements::ReturnStmt>(s)
                self._leaves += 1
                if n->value != &null {
                    self._return(n->value)
                    return s
                }

                self._run_finallys_to(0)
                self._exit(
                    if (self._fn == &null) => (MOVE_ON_RETURN) else => MOVE_ON_OTHER,
                )

                self._st.dead = true
                return s
            } case StmtKind::PanicStmt {
                var *n = cast<Statements::PanicStmt>(s)
                if !is_null_addr(n->payload) {
                    self.dispatch_expr(n->payload)
                }

                self._leave_by_panic(self._panic_type(n->payload))
                self._st.dead = true
                return s
            } case StmtKind::RuntimeAssertStmt {
                // The message runs on the condition's false state, and no path
                // through it reaches the next statement
                var *n = cast<Statements::RuntimeAssertStmt>(s)
                var r  = self._cond(n->condition)
                if n->message != &null {
                    self._st = r.f
                    self.dispatch_expr(n->message)
                }

                self._st = r.t
                return s
            } case StmtKind::StaticAssertStmt {
                if cast<Statements::StaticAssertStmt>(s)->unknown_body {
                    self._st.dead = true
                }

                return RecursiveASTVisitor<MoveCheck>::dispatch_stmt(self, s)
            } case StmtKind::LabeledStmt {
                var *n = cast<Statements::LabeledStmt>(s)
                self._pending_has_label = true
                self._pending_label     = n->label
                if !is_null_addr(n->inner) {
                    self.dispatch_stmt(n->inner)
                }

                self._pending_has_label = false
                return s
            } case StmtKind::BreakStmt {
                var *n = cast<Statements::BreakStmt>(s)
                var f  = self._target_frame(n->has_label, n->label)
                self._leaves += 1
                if f != usize::MAX {
                    self._run_finallys_to(self._loops[f].block_depth)
                    self._loops[f].breaks.push(self._st.copy())
                }

                self._st.dead = true
                return s
            } case StmtKind::ContinueStmt {
                var *n = cast<Statements::ContinueStmt>(s)
                var f  = self._target_frame(n->has_label, n->label)
                self._leaves += 1
                if f != usize::MAX {
                    self._run_finallys_to(self._loops[f].block_depth)
                    self._loops[f].continues.push(self._st.copy())
                }

                self._st.dead = true
                return s
            } default {
                return RecursiveASTVisitor<MoveCheck>::dispatch_stmt(self, s)
            }
        }
    }
}
