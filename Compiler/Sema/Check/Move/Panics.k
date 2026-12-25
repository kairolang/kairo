/// --- The Kairo Project --------------------- Sema/Check/Move/Panics.k --- ///
///
///   MoveCheck, part: panic paths and `try`. The path a panic takes from a call
///   marks what a panic leaves: the catch arms of the enclosing `try`, or the
///   caller's own panic exit. The path is taken once per panic type known
///   statically (a `panic X`, a call with a declared set, a callee's own
///   record): a typed catch arm receives only the panics it catches
///   (_arm_entry_of), and one that catches the type stops it. A panic met in a
///   finally body does not walk the pending bodies again.
///
///   \par Boundary
///     Called by Calls.k, Args.k, Exprs.k and Stmts.k (`try`, `panic`), Flow.k
///     (a loop condition). Writes `_tries` frames, `_bare_binds`, `_leaves` and
///     `_st`; leaves the body through Exits.k.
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

import AST::DeclFacts::decl_is_imported
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    MOVE_ON_PANIC,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types::FunctionPointerType
import Sema::Check::EffectPropagation::{
    panic_dep,
    pset_add,
    pset_has,
}
import Sema::Check::Move::Conds
import Sema::Check::Move::Exits
import Sema::Check::Move::Flow
import Sema::Check::Move::Frames::{
    CallMarks,
    TryFrame,
}
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::State::{
    MoveState,
    move_join,
}

extend MoveCheck {
    /// The current path may leave by a panic here, with the parts of `cm`
    /// a panic of the call leaves moved-from: the state goes to the catch
    /// arms of each enclosing `try` up to one that catches everything, and
    /// past them out of the body when the body may panic. The current path
    /// itself goes on unchanged.
    prot fn _panic_path(self, const cm: CallMarks) {
        self._panic_path_of(cm, false, Vector<*Type>())
    }

    /// _panic_path for a call that panics only with the types of `set`
    /// when `known` (its declared set), and with any type otherwise. The
    /// path is taken once per type the panic can be known to have, marked
    /// with the parts moved on a panic of that type (MoveOut::pcount), so a
    /// typed catch arm receives only those; with the set not known, once
    /// more for a panic of any other type, marked with the parts moved on a
    /// panic of any type.
    prot fn _panic_path_of(self, const cm: CallMarks, known: bool, const set: [*Type]) {
        if self._st.dead {
            return
        }

        if self._tries.is_empty() && !self._body_panics {
            return
        }

        var tys: [*Type]
        if known {
            for var i: usize = 0; i < set.size(); ++i {
                pset_add(&self._tu, &tys, set[i])
            }
        } else {
            for var i: usize = 0; i < cm.parts.size() && i < cm.ptys.size(); ++i {
                if (cm.when[i] & MOVE_ON_PANIC) == 0 {
                    continue
                }

                for var k: usize = 0; k < cm.ptys[i].size(); ++k {
                    pset_add(&self._tu, &tys, cm.ptys[i][k])
                }
            }
        }

        var saved = self._st.copy()
        for var i: usize = 0; i < tys.size(); ++i {
            self._st = saved.copy()
            var ty: *Type? = tys[i]
            if panic_dep(ty) {
                ty = &null
            }

            self._apply(self._panic_marks(cm, tys[i]), MOVE_ON_PANIC)
            self._leave_by_panic(ty)
        }

        if !known || tys.is_empty() {
            self._st = saved.copy()
            self._apply(self._panic_marks(cm, &null), MOVE_ON_PANIC)
            self._leave_by_panic(&null)
        }

        self._st = saved
    }

    /// The parts of `cm` moved-from by a panic of type `ty`: those a
    /// panic of any type moves, and, when `ty` is known, those its type
    /// moves.
    priv fn _panic_marks(self, const cm: CallMarks, ty: *Type?) -> CallMarks {
        var out = CallMarks{}
        for var i: usize = 0; i < cm.parts.size(); ++i {
            if (cm.when[i] & MOVE_ON_PANIC) == 0 {
                continue
            }

            var tys = if (i < cm.ptys.size()) => (cm.ptys[i].copy()) else => Vector<*Type>()
            if !tys.is_empty() && (ty == &null || !pset_has(&tys, ty)) {
                continue
            }

            out.parts.push(cm.parts[i].copy())
            out.when.push(cm.when[i])
            out.ptys.push(tys)
        }

        return out
    }

    /// The type a `panic` of `p` raises, or null when it is not known
    /// statically: a type parameter, or a rethrow of what a bare arm caught.
    prot fn _panic_type(self, p: *Expr?) -> *Type? {
        if p == &null || p->is_poisoned() || p->type_ == &null {
            return &null
        }

        var *x? = self._tu.strip_parens(p)
        if x != &null && isa<NamedIdentExpr>(x) {
            var *d? = cast<NamedIdentExpr>(x)->resolved_decl
            if d != &null && self._bare_binds.count(d as usize as u64) != 0 {
                return &null
            }
        }

        var *t? = canon_unqual(p->type_)
        if t == &null || panic_dep(t) || self._tu.is_never(t) {
            return &null
        }

        return t
    }

    /// One arm of a `try`, by its filter (null for a bare arm) and its
    /// binding, onto `fr` (TryFrame::arm_any, arm_ty, types): a C++
    /// exception arm (`is_cxx`, _cxx_arm) marks the frame cxx_arm, and a
    /// bare arm catch_all.
    prot fn _arm_of(self, @inout fr: TryFrame, is_cxx: bool, filter: *Type?, bind: *Decl?) {
        if self._cxx_arm(is_cxx, filter) {
            fr.cxx_arm = true
        } else if filter == &null {
            fr.catch_all = true
        }

        var one: [*Type]
        var c:   *Type?  = null
        if filter != &null {
            c = filter->canonical
        }

        var any = c == &null || panic_dep(c)
        if !any {
            var *rd? = self._tu.record_decl(canon_unqual(c))
            any = rd != &null && decl_is_imported(rd)
        }

        if !any {
            pset_add(&self._tu, &one, c)
            pset_add(&self._tu, &fr.types, c)
        }

        if filter == &null && bind != &null {
            self._bare_binds.insert(bind as usize as u64)
        }

        fr.arm_any.push(any as u8)
        fr.arm_ty.push(one)
    }

    /// A panic of type `ty` (null: not known statically) leaves the
    /// current path (it is dead after): the pending finally bodies of the
    /// blocks it leaves run over it, each enclosing `try` it reaches takes
    /// the state for its catch arms, up to one with a bare arm or an arm of
    /// exactly `ty`, and one that passes them all leaves the body (_exit).
    prot fn _leave_by_panic(self, ty: *Type?) {
        if self._st.dead {
            return
        }

        self._leaves += 1

        // Each block is left once: its bodies run before the first `try`
        // outside it takes the state.
        var open = self._blocks.size()
        var i    = self._tries.size()
        while i > 0 {
            i = i - 1
            if self._fin_depth == 0 {
                self._run_finallys_between(open, self._tries[i].block_depth)
            } else {
                self._exit_check_between(open, self._tries[i].block_depth)
            }

            open = self._tries[i].block_depth

            if self._st.dead {
                return
            }

            self._tries[i].panics.push(self._st.copy())
            self._tries[i].panic_ty.push(ty)
            if self._tries[i].catch_all || (ty != &null && pset_has(&self._tries[i].types, ty)) {
                self._st.dead = true
                return
            }
        }

        if self._fin_depth == 0 {
            self._run_finallys_between(open, 0)
        } else {
            self._exit_check_between(open, 0)
        }

        self._exit_by(MOVE_ON_PANIC, ty)
        self._st.dead = true
    }

    /// A call to `f`, or through a value of type `fp`, can leave by a
    /// panic: either is marked `panic`. A call whose callee is neither is
    /// taken to.
    prot fn _may_panic(self, f: *FunctionDecl?, fp: *FunctionPointerType?) -> bool {
        if f != &null {
            return f->is_panic()
        }

        if fp != &null {
            return fp->canon_panics || fp->is_panic()
        }

        return true
    }

    /// The state catch arm `arm` of a `try` starts from. A panic reaches
    /// the arms only from the points `met` recorded (_leave_by_panic):
    /// every call and user operator that may panic, every `panic`, every
    /// iteration of a `for`. An arm takes the points whose panic it can
    /// catch: all of them for a bare arm, those of its filter's type or of
    /// a type not known statically for a typed one. A C++ exception arm
    /// catches what C++ code throws, at points the walk does not see, so
    /// the entry joins the state before the body and after it, as it does
    /// when no point was recorded. `walked` is the join of the arms before
    /// this one: what they reported stays reported.
    prot fn _arm_entry_of(self,
                          const before: MoveState,
                          const after:  MoveState,
                          const met:    TryFrame,
                          const walked: MoveState,
                          has_cxx:      bool,
                          arm:          usize) -> MoveState {
        var entry = before.copy()
        if has_cxx || met.panics.is_empty() {
            entry = move_join(entry, after)
        }

        var any = arm >= met.arm_any.size() || met.arm_any[arm] != 0
        var tys = if (arm < met.arm_ty.size()) => (met.arm_ty[arm].copy()) else => Vector<*Type>()
        for var i: usize = 0; i < met.panics.size(); ++i {
            var ty: *Type? = null
            if i < met.panic_ty.size() {
                ty = met.panic_ty[i]
            }

            if any || ty == &null || pset_has(&tys, ty) {
                entry = move_join(entry, met.panics[i])
            }
        }

        // One move is one error: an arm that reads what an earlier arm has
        // reported stays quiet. Only for what is already moved here, so an
        // arm's own move is still its own error.
        for var i: usize = 0; i < walked.reported.size(); ++i {
            var *d = walked.reported[i]
            if entry.holds_move(d) && !entry.was_reported(d) {
                entry.reported.push(d)
            }
        }

        return entry
    }

    /// Some `try` open here has a C++ exception arm: a C++ call may leave
    /// its body where the walk does not see.
    prot fn _in_cxx_try(self) -> bool {
        for var t: usize = 0; t < self._tries.size(); ++t {
            if self._tries[t].cxx_arm {
                return true
            }
        }

        return false
    }

    /// A user operator `opd` marked `panic` may leave the path by a panic.
    prot fn _operator_panics(self, opd: *Decl?) {
        var *f? = dyn_cast_if_present<FunctionDecl>(opd)
        if f != &null && f->is_panic() {
            self._panic_path(CallMarks{})
        }
    }

    /// A `catch` arm of a C++ exception: PanicEffectChecking marks it
    /// (`is_cxx`) only after this pass, so the filter is read the way it
    /// reads it there, a record imported from C++.
    priv fn _cxx_arm(self, marked: bool, filter: *Type?) -> bool {
        if marked {
            return true
        }

        if filter == &null || filter->canonical == &null {
            return false
        }

        var *d? = self._tu.record_decl(canon_unqual(filter->canonical))
        return d != &null && decl_is_imported(d)
    }
}
