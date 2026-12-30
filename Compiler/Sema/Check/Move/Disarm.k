/// --- The Kairo Project --------------------- Sema/Check/Move/Disarm.k --- ///
///
///   MoveCheck, part: the sites the LocalEnds providers count
///   (Optimize/LocalDisposition.k). A local's row is declared where the local
///   is; a real transfer of a whole local is a disarm site, of a by-value field
///   chain a part site; a site met on every path joins the must-set; at an exit
///   of a local's scope its moved parts go to the row.
///
///   \par Boundary
///     Called by Stmts.k (_declare_local), Marks.k, Pending.k, Returns.k,
///     Flow.k, Closures.k, Assign.k and Calls.k. Writes `_ends`,
///     MoveState::disarmed and parts.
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
    Type,
}
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    FieldDecl,
    VariableDecl,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Optimize::LocalDisposition::{
    disarm_refusal,
    disarm_storage_refusal,
    part_moved_refusal,
    part_record_refusal,
}
import Sema::Check::Move::Lifecycle
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Places::MovePlace
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
}

extend MoveCheck {
    /// The LocalEnds row of `vd`, a local the innermost open block declares:
    /// whether its moves may disarm and whether its storage may be the
    /// union, decided where it is declared.
    prot fn _declare_local(self, vd: *VariableDecl) {
        // Before the row: a local that starts empty never
        // disarms (disarm_storage_refusal reads the mark).
        self._delays_init(vd)

        // A local of a script's top-level statements (no body open) never
        // disarms: only `finally()` gives it union storage (MoveCheck::run
        // settles them).
        self._ends.declare(
            vd,
            if (self._for_init) => ("it is a C-style for's variable") else => "",
            self.sc->opts.destructive_moves
                && self._body_refusal.size() == 0
                && self._bodies > 0
                && disarm_refusal(self.sc, vd).size() == 0,
            self.sc->opts.destructive_moves
                && self._body_refusal.size() == 0
                && self._fn != &null
                && disarm_storage_refusal(vd).size() == 0,
        )

        // Inside a `try` with a C++ exception arm, a C++ call
        // may leave this local's scope where the walk does not see.
        for var t: usize = 0; t < self._tries.size(); ++t {
            if self._tries[t].cxx_arm {
                self._ends.spoil_parts(vd)
                self._ends.alive_at_exit(vd)

                self._ends.alive_unmoved_at_exit(vd)
            }
        }
    }

    /// `e`, a real transfer of the whole local `d` (a `return d` when `ret`),
    /// is a site the disarm provider counts (LocalEnds::moved_at), a dead
    /// path's included: EmitIR writes it wherever it is. One inside a
    /// `finally { }` body, which runs once per exit of its block, or in an
    /// operand C++ never evaluates, rules out all of `d`'s. On a live path
    /// the local joins the must-set, unless the walk cannot place the
    /// site on every path it stands on (_no_must).
    prot fn _disarm_site(self, d: *Decl, e: *Expr, ret: bool) {
        if !self._ends.is_cand(d) {
            return
        }

        var ok = self._fin_depth == 0 && self._uneval == 0
        if ret {
            self._ends.returned_at(d, e, ok)
        } else {
            self._ends.moved_at(d, e, ok)
        }

        self._must_disarm(d, ok)
    }

    /// `e`, a real transfer of the part `pl` of a local: a site the
    /// provider of part moves counts (LocalEnds::part_moved_at). It can be
    /// left out of the local's destruction only when it is a chain of
    /// by-value fields straight from the local, into the same type, every
    /// record on the way passes part_record_refusal and the part's type
    /// part_moved_refusal, and the walk places it on every path it stands
    /// on, outside a `finally { }` body and an unevaluated operand, in a
    /// function's own body. On a live path the part joins the must-set.
    prot fn _part_site(self, const pl: MovePlace, e: *Expr, dest: *Type?) {
        if !self._ends.is_pcand(pl.d) {
            return
        }

        var ok = self._fin_depth == 0
            && self._uneval == 0
            && self._no_must == 0
            && self._fn != &null
            && !pl.has_ptr
            && !pl.deref
            && !pl.starred
            && !pl.opaque
            && self._same_type(dest, e->type_)
            && self._part_chain_ok(pl, e)
        self._ends.part_moved_at(pl.d, pl.path, pl.segs, ok)
        if ok && !self._st.dead && !self._st.has_part(pl.d, pl.path) {
            var mp = MovedPart()
            mp.d    = unwrap!(pl.d)
            mp.path = pl.path.copy()
            self._st.parts.push(mp)
        }
    }

    /// `e` is `x.f1. ... .fn` on the local `pl.d`: `.` steps naming
    /// by-value fields (no tuple ordinal), each record on the way and the
    /// moved field's type as _part_site requires.
    priv fn _part_chain_ok(self, const pl: MovePlace, e: *Expr) -> bool {
        var *c? = dyn_cast_if_present<ChainExpr>(self._tu.strip_parens(e))
        if c == &null
            || c->base == &null
            || c->steps.size() == 0
            || c->steps.size() != pl.segs.size() {
            return false
        }

        var *b? = dyn_cast_if_present<NamedIdentExpr>(
            self._tu.strip_parens(c->base),
        )

        if b == &null || b->resolved_decl != pl.d {
            return false
        }

        var *rec? = unwrap!(c->base)->type_
        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st  = c->steps.get(i)
            var *fd? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
            if st->access_kind != ChainExpr::AccessKind::Dot
                || fd == &null
                || fd->is_static()
                || st->is_tuple_index()
                || pl.segs[i] != st->resolved_decl {
                return false
            }

            if part_record_refusal(self.sc, rec, self._fn).size() > 0 {
                return false
            }

            rec = st->resolved_type
        }

        return part_moved_refusal(self.sc, e->type_).size() == 0
    }

    /// `d`, a local whose part moves may be left out of its destruction,
    /// is alive at an exit of its scope: the parts moved out on some path
    /// and on every path here go to LocalEnds::part_exit.
    prot fn _part_exit(self, d: *Decl) {
        if !self._ends.is_pcand(d) {
            return
        }

        var may:  [string]
        var must: [string]
        for var i: usize = 0; i < self._st.moved.size(); ++i {
            // a field left unset is still destroyed: a record element of
            // an unset array may hold live fields
            if self._st.moved[i].d == d && self._st.moved[i].kind != MoveKind::Unset {
                may.push(self._st.moved[i].path.copy())
            }
        }

        for var i: usize = 0; i < self._st.parts.size(); ++i {
            if self._st.parts[i].d == d {
                must.push(self._st.parts[i].path.copy())
            }
        }

        self._ends.part_exit(d, may, must)
    }

    /// A value may be stored into `d` here. After a move of the whole local
    /// it goes into the moved-from object, and only that object's destructor
    /// can release it.
    prot fn _stored_after_move(self, d: *Decl?) {
        if !self._st.dead
            && self._ends.is_cand(d)
            && (self._st.is_disarmed(d) || self._st.index_of(d, "") != usize::MAX) {
            self._ends.spoil(d)
        }
    }

    /// A disarm site of `d` that can disarm (`ok`) is reached here: on a
    /// live path the walk can place, `d` joins the must-set.
    prot fn _must_disarm(self, d: *Decl?, ok: bool) {
        if ok && !self._st.dead && self._no_must == 0 && !self._st.is_disarmed(d) {
            self._st.disarmed.push(unwrap!(d))
        }
    }
}
