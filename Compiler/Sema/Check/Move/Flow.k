/// --- The Kairo Project ----------------------- Sema/Check/Move/Flow.k --- ///
///
///   MoveCheck, part: forks and joins. N alternatives from one entry state (the
///   arm bookkeeping), the `if` expression and its arms, loops, the finally
///   bodies a jump runs, and the exits of a block's locals.
///
///   \par Loops
///     A loop body is walked TWICE, the second time with the back edge joined
///     in, so a move on iteration one that is read on iteration two is seen;
///     diagnostics are deduplicated by (binding, use).
///
///   \par Finally bodies
///     A `finally` body is NOT walked where it is written. It runs when its
///     block is LEFT, so it is recorded as pending on that block and walked at
///     every exit of it over the state at that exit: the block's end, and each
///     return, break, continue or panic that leaves it (return and panic after
///     their operand; every open block, innermost first; break and continue
///     down to the loop body's). A call that does not return leaves no block:
///     the process ends and no destructor runs, so no body is walked on that
///     path. The body's own moves and clears persist past a fallthrough, break
///     or continue, which is where they happen.
///
///   \par Boundary
///     Called by Stmts.k, Exprs.k, Patterns.k, Returns.k and Panics.k. Writes
///     `_st`, `_arm_*`, `_loops`, `_fin_depth`; reads the block stacks Stmts.k
///     keeps.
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

import AST::Node::Base::{
    Decl,
    Expr,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::BooleanLiteralExpr
import AST::Node::Statements
import Sema::Check::ClassLifecycle::{
    cannot_move,
    moves_on_pass,
}
import Sema::Check::Move::Conds
import Sema::Check::Move::Copies
import Sema::Check::Move::Disarm
import Sema::Check::Move::Frames::{
    CallMarks,
    LoopFrame,
}
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Panics
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::State::{
    MoveState,
    move_join,
}
import Sema::Check::Move::Transfers
import Support::NullAddr::is_null_addr
import Token::Token::Token

extend MoveCheck {
    /// Block `i` is left on the current path: a local it declared that is
    /// not ended on every path here is alive at an exit of its scope.
    priv fn _exit_check(self, i: usize) {
        if self._st.dead || i >= self._block_locals.size() {
            return
        }

        // A local the state does not name leaves the same record at every
        // exit, so the first such exit is the last one that visits it: the
        // cost of an exit follows the state, not the locals in scope.
        var named: llvm::DenseSet<u64>
        var id                         = self._block_ids[i]
        for var k: usize = 0; k < self._st.moved.size(); ++k {
            self._exit_named(&named, self._st.moved[k].d, id)
        }

        for var k: usize = 0; k < self._st.parts.size(); ++k {
            self._exit_named(&named, self._st.parts[k].d, id)
        }

        for var k: usize = 0; k < self._st.ended.size(); ++k {
            self._exit_named(&named, self._st.ended[k], id)
        }

        for var k: usize = 0; k < self._st.disarmed.size(); ++k {
            self._exit_named(&named, self._st.disarmed[k], id)
        }

        var *owed       = &self._block_locals[i]
        var kept: usize = 0
        for var k: usize = 0; k < owed->size(); ++k {
            var *d = (*owed)[k]
            if named.count(d as usize as u64) != 0 {
                (*owed)[kept] = d
                kept += 1
            } else {
                self._exit_local(d)
            }
        }

        owed->truncate(kept)
    }

    /// `d` is named by the state at an exit of the block numbered `id`:
    /// visited there once when the block declared it.
    priv fn _exit_named(self, named: *llvm::DenseSet<u64>, d: *Decl, id: u64) {
        var key = d as usize as u64
        if named->count(key) != 0 {
            return
        }

        named->insert(key)
        var it = self._local_block.find(key)
        if it != self._local_block.end() && it->second == id {
            self._exit_local(d)
        }
    }

    /// Local `d` is alive at an exit of its scope unless ended on every
    /// path here.
    priv fn _exit_local(self, d: *Decl) {
        if self._st.is_ended(d) {
            return
        }

        self._part_exit(d)
        self._ends.alive_at_exit(d)
        // Moved only while the move's mark is still there: a mark taken back
        // some other way than an assignment leaves the object to the flag.
        var returned = d == self._returning && self._st.is_disarmed(d)
        if (!self._st.is_disarmed(d) || self._st.index_of(d, "") == usize::MAX) && !returned {
            self._ends.alive_unmoved_at_exit(d)
        }
    }

    /// The blocks below index `from` down to index `to` are left.
    prot fn _exit_check_between(self, from: usize, to: usize) {
        var i = from
        while i > to {
            i = i - 1
            self._exit_check(i)
        }
    }

    /// Each arm runs on its condition's true state; the next condition, and
    /// the `else`, on the previous one's false state. The expression is a
    /// value, so an arm is transferred into it (_if_arm) in that arm's state.
    prot fn _if_expr(self, n: *Expressions::IfExpr) {
        var r   = self._cond(n->condition)
        var acc = MoveState()
        acc.dead = true
        self._st = r.t
        if !is_null_addr(n->then_expr) {
            self.dispatch_expr(n->then_expr)
            self._if_arm(n->then_expr, "if")
        }

        acc = move_join(acc, self._st)
        var rest = r.f
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            var *arm = n->else_ifs.get(i)
            self._st = rest
            var ar = self._cond(arm->condition)
            self._st = ar.t
            if !is_null_addr(arm->body) {
                self.dispatch_expr(arm->body)
                self._if_arm(arm->body, "if")
            }

            acc  = move_join(acc, self._st)
            rest = ar.f
        }

        self._st = rest
        if !is_null_addr(n->else_expr) {
            self.dispatch_expr(n->else_expr)
            self._if_arm(n->else_expr, "if")
        }

        self._st = move_join(acc, self._st)
    }

    /// An arm of a MOVE type that names a place: C++'s `?:` copies an
    /// lvalue operand into its result, and a MOVE type has no copy. The
    /// last expression of a statement expression (`kw` "statement") is the
    /// same: the block copies it into its value. An assignment (`x = v`)
    /// yields the place it stored into, so it moves out of that place. A
    /// local or by-value parameter moves into the value, tracked as any
    /// transfer is; any other place (a field, an element, a dereference)
    /// is refused, since moving out of it would leave it moved-from where
    /// nothing tracks it. A COPY arm is left to C++'s copy. `kw` is the
    /// expression's keyword: a `match` arm that is not one of its binders
    /// is read the same way. A NON_TRANSFER arm that names a place has
    /// neither: a local or by-value parameter would move (SC051E), any
    /// other place copy (SC182E); a temporary arm is built in place.
    prot fn _if_arm(self, e: *Expr?, const kw: string) {
        if e == &null || e->is_poisoned() {
            return
        }

        var *x? = self._tu.strip_parens(e)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        var *place? = x
        var *asn?   = dyn_cast_if_present<Expressions::AssignOperatorExpr>(x)
        if asn != &null && !is_null_addr(unwrap!(asn)->lhs) {
            place = self._tu.strip_parens(unwrap!(asn)->lhs)
        }

        var noun = if (kw == "statement") => ("statement expression") else => f"'{kw}' expression"

        var part = if (kw == "statement") => ("last expression") else => "arm"

        if !moves_on_pass(self.sc, e->type_) {
            if !cannot_move(self.sc, e->type_) {
                // A value of a generic type moves in the instances that
                // cannot copy it (Pending.k).
                if e->type_ != &null {
                    self._dependent_transfer(unwrap!(e))
                }

                return
            }

            if self._returned_local(place) {
                self._unmovable(unwrap!(e))
            } else {
                self._uncopyable_place(
                    unwrap!(e),
                    f"into the value of the {noun}",
                )
            }

            return
        }

        if self._returned_local(place) {
            self._transfer(e, f"into the value of the {noun}", e->type_)
            return
        }

        var art = if (kw == "if") => ("an") else => "a"
        self._no_copy(
            e,
            f"{art} {noun} copies this {part} into its value, and moving out of it would leave the place moved-from",
        )
    }

    prot fn _arms_start(self) {
        self._arm_entry.push(self._st.copy())
        var dead = MoveState()
        dead.dead = true
        self._arm_acc.push(dead)
        self._arm_any.push(0)
    }

    prot fn _arm_begin(self) {
        self._st = self._arm_entry[self._arm_entry.size() - 1].copy()
    }

    prot fn _arm_end(self) {
        var top = self._arm_acc.size() - 1
        self._arm_acc[top] = move_join(self._arm_acc[top], self._st)
        self._arm_any[top] = 1
    }

    /// `fallthrough`: the construct may run no arm at all (an `if` with no
    /// `else`), so the entry state is one of the paths.
    prot fn _arms_finish(self, fallthrough: bool) {
        var top   = self._arm_acc.size() - 1
        var acc   = self._arm_acc.remove(top)
        var entry = self._arm_entry.remove(top)
        var any   = self._arm_any[top] != 0
        self._arm_any.pop()
        if fallthrough || !any {
            acc = move_join(acc, entry)
        }

        self._st = acc
    }

    /// Two passes over the body: the second starts from the join of the
    /// entry state and the first pass's exit, so a move on iteration one is
    /// visible to a read on iteration two. The second is skipped when that
    /// join says nothing new (MoveState::adds_nothing): it would end as the
    /// first did, and nested loops would walk 2^depth times for it.
    /// `continue` states join the back
    /// edge; `break` states join the exit. The exit is reachable without
    /// entering the body at all (a false condition), so the entry state is
    /// a path too, when `finite`. With a condition, the body starts from
    /// its true state and the loop is left from its false state, at the
    /// entry, at the second pass's head, and once more over the second
    /// pass's back edge. An infinite loop (`loop`, `while
    /// true`, a C-style `for` with no condition; ReturnPathCheck's rule) is
    /// left only by a `break`, so its exit is the join of the breaks alone:
    /// neither the entry state nor the back edge reaches past it, and with
    /// no break the code after it is dead.
    prot fn _loop(self,
                  cond:   *Expr?,
                  body:   *Statements::CompoundStmt,
                  update: *Expr?,
                  finite: bool,
                  rf:     *Statements::RangedForStmt?) {
        var entry = self._st.copy()
        // The body CompoundStmt is dispatched next and lands at exactly this
        // index: cond and update are expressions, an IndexedForStmt init a
        // DeclStmt, and none opens a block.
        var frame = LoopFrame()
        frame.block_depth       = self._blocks.size()
        frame.has_label         = self._pending_has_label
        frame.label             = self._pending_label
        frame.done.dead         = true
        self._pending_has_label = false
        self._loops.push(frame)

        var fresh = self._declared.size()
        var exit1 = self._loop_pass(cond, body, update, rf)
        self._st = move_join(entry, exit1)
        var head = self._st.copy()
        // Only a `break` leaves an infinite loop, and the first pass's do
        // not hold the transfers pending at the back edge.
        var exit2 = if head.adds_nothing(entry, self._declared, fresh, finite) => exit1
                    else => self._loop_pass(cond, body, update, rf)
        if finite && cond != &null {
            self._st = move_join(head, exit2)
            var last = self._cond(cond)
            var top  = self._loops.size() - 1
            self._loops[top].done = move_join(self._loops[top].done, last.f)
        }

        var fr = self._loops.remove(self._loops.size() - 1)

        var out = MoveState()
        out.dead = true
        if finite && cond != &null {
            out = fr.done
        } else if finite {
            out = move_join(head, exit2)
            out = move_join(out, entry)
        }

        for var i: usize = 0; i < fr.breaks.size(); ++i {
            out = move_join(out, fr.breaks[i])
        }

        self._st = out
    }

    /// Walk the pending bodies of block `i`, last declared first (LIFO with
    /// the block's locals), over the current state. Each body is a
    /// block of its own and opens its own frame on top; block `i` stays
    /// open, since the caller is still inside it structurally.
    prot fn _run_block_finallys(self, i: usize) {
        var k = self._blocks[i].size()
        while k > 0 {
            k = k - 1
            var *fin = self._blocks[i][k]
            if !is_null_addr(fin) && !is_null_addr(fin->body) {
                // An open `try` takes the state of a panic in the body, and
                // an open operand list the moves made in it.
                var key = (fin as usize as u64)
                var clear = self._tries.is_empty()
                    && self._list_mark == usize::MAX
                    && self._st.is_clear()
                if clear && self._fin_clear.count(key) != 0 {
                    continue
                }

                var moves  = self._ends.clock
                var leaves = self._leaves
                var errors = self.n_errored
                self._fin_depth += 1
                self.dispatch_stmt(fin->body)
                self._fin_depth -= 1
                if clear
                    && self._st.is_clear()
                    && self._ends.clock == moves
                    && self._leaves == leaves
                    && self.n_errored == errors {
                    self._fin_clear.insert(key)
                }
            }
        }

        // After the bodies: they run before the block's locals die.
        self._exit_check(i)
    }

    /// A jump out of every block from the innermost down to index `to`:
    /// their pending bodies run, innermost block first.
    prot fn _run_finallys_to(self, to: usize) {
        self._run_finallys_between(self._blocks.size(), to)
    }

    /// The blocks below index `from` down to index `to` are left:
    /// their pending bodies run, innermost block first.
    prot fn _run_finallys_between(self, from: usize, to: usize) {
        var i = from
        while i > to {
            i = i - 1
            self._run_block_finallys(i)
        }
    }

    /// The frame a break/continue jumps to: the innermost loop, or the one
    /// its label names. A label that names none was LoopContextCheck's
    /// SC012E; usize(-1) then, and the jump only ends the path.
    prot fn _target_frame(self, has_label: bool, label: Token) -> usize {
        var i = self._loops.size()
        if !has_label {
            return if (i > 0) => (i - 1) else => usize::MAX
        }

        while i > 0 {
            i = i - 1
            if self._loops[i].has_label && self._loops[i].label.imm == label.imm {
                return i
            }
        }

        return usize::MAX
    }

    prot fn _is_true_literal(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        if !isa<BooleanLiteralExpr>(e) {
            return false
        }

        return cast<BooleanLiteralExpr>(e)->value
    }

    /// One walk of cond -> body -> update, from the current state; returns
    /// the back-edge state (body exit joined with every `continue`).
    priv fn _loop_pass(self,
                       cond:   *Expr?,
                       body:   *Statements::CompoundStmt,
                       update: *Expr?,
                       rf:     *Statements::RangedForStmt?) -> MoveState {
        var top = self._loops.size() - 1
        self._loops[top].continues.clear()
        // Each step of a `for` may panic (its `op in`).
        if rf != &null {
            self._panic_path(CallMarks{})
        }

        if cond != &null {
            var r = self._cond(cond)
            self._loops[top].done = move_join(self._loops[top].done, r.f)
            self._st              = r.t
        }

        // A `for` binding is a new binding each iteration, bound to the next
        // element: last iteration's move out of it says nothing about this
        // one, as a `var` in the body says nothing (traverse_variable_decl).
        if rf != &null {
            for var i: usize = 0; i < rf->bindings.size(); ++i {
                var *bd? = rf->bindings.get(i)->decl
                if bd != &null {
                    self._st.clear(bd, "")
                }
            }
        }

        self._traverse_block(body)
        for var i: usize = 0; i < self._loops[top].continues.size(); ++i {
            self._st = move_join(self._st, self._loops[top].continues[i])
        }

        if update != &null {
            self.dispatch_expr(update)
        }

        return self._st.copy()
    }
}
