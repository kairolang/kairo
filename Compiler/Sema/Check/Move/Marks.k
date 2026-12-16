/// --- The Kairo Project ---------------------- Sema/Check/Move/Marks.k --- ///
///
///   MoveCheck, part: moved-from marks. The storage a transfer names becomes
///   moved-from (a binding, a part of one, what a pointer in one points at, or
///   the container of an element); a temporary or a call's result records
///   nothing. A real transfer of a whole local, or of a part, is also a site
///   the LocalEnds providers count (Disarm.k). Taking an address marks the
///   binding aliased (`_addr`): a pending move out of it stays a copy.
///
///   \par Boundary
///     The one writer of MoveState::moved for transfers (MoveState::mark
///     through _mark_part); Lifecycle.k writes the finalize marks itself.
///     Writes `_addr` and the parameter rows' dirty flag of `_ends`.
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
    Expr,
    Type,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Optimize::LocalDisposition::record_real_transfer
import Sema::Check::Move::Disarm
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
}

extend MoveCheck {
    /// `mp` joins the moved set. A mark of a parameter's row that is not
    /// one of the row's own real transfers of the whole of it (another
    /// kind of move, a part, a capture, what a callee leaves) may leave
    /// the object moved-from where no flag says so: its guard could not
    /// tell, so the row is the caller's (LocalEndRow::dirty). Said here,
    /// where the mark is made, since a join keeps only one mark of a
    /// place (MoveState::mark). A mark made where a real transfer has moved the parameter
    /// on every path says nothing new: what a callee leaves moved-from in
    /// an argument it was handed is that transfer.
    prot fn _mark_part(self, const mp: MovedPart) {
        if self._ends.is_param(mp.d)
            && !self._st.is_disarmed(mp.d)
            && !(mp.kind == MoveKind::Transfer
                && mp.path.size() == 0
                && self._ends.is_site(mp.d, mp.site)) {
            self._ends.dirty_at_exit(mp.d)
        }

        self._st.mark(mp)
    }

    /// `e`, or the binding it is a part of (`x`, `x.f`, `x[i]`, through
    /// any steps), has its address taken: see _addr.
    prot fn _mark_addr(self, e: *Expr) {
        var *x? = self._tu.strip_parens(e)
        while x != &null {
            if isa<Expressions::UnaryOperatorExpr>(x)
                && cast<Expressions::UnaryOperatorExpr>(x)->is_mode_marker {
                x = self._tu.strip_parens(
                    cast<Expressions::UnaryOperatorExpr>(x)->operand,
                )

                continue
            }

            if isa<ChainExpr>(x) {
                x = self._tu.strip_parens(cast<ChainExpr>(x)->base)
                continue
            }

            if isa<Expressions::SubscriptExpr>(x) {
                x = self._tu.strip_parens(
                    cast<Expressions::SubscriptExpr>(x)->base,
                )

                continue
            }

            break
        }

        if x == &null || !isa<NamedIdentExpr>(x) {
            return
        }

        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        if d != &null {
            self._addr.insert(d as usize as u64)
            self._st.drop_link(d)
            // A pointer into the local can store a value into its storage
            // after a move, which nothing would then destroy.
            self._ends.spoil(d)
        }
    }

    /// An address taken of a `for` binding is an address into what it
    /// iterates: that binding's address is taken too (_for_bind).
    prot fn _settle_addr(self) {
        for var i: usize = 0; i < self._for_bind.size(); ++i {
            if self._addr.count(self._for_bind[i] as usize as u64) != 0 {
                self._addr.insert((if (self._for_over[i] != null) => (unwrap!(self._for_over[i]) as usize) else => (0 as usize)) as u64)
            }
        }
    }

    /// The storage `e` names becomes moved-from: a binding, a part of one
    /// (`p.a.b`, `self.r`), what a pointer in one points at (`p->r`, `*p`),
    /// or, for an element (`v[i]`, `h.items[0].s`), the container it is in.
    /// A temporary or a call's result records nothing.
    prot fn _mark(self,
                  e:         *Expr,
                  const how: string,
                  kind:      MoveKind     = MoveKind::Transfer,
                  dest:      *Type? = null) {
        // `unwrap!(x)` takes the payload out of `x`: `x` is moved-from. It is
        // not a transfer of the whole local, whose own type is the nullable,
        // so no provider may leave `x`'s destruction out for it.
        var *src? = self._unwrapped(e)
        var pl    = self._place(src)
        if pl.d == &null || !pl.whole {
            return
        }

        // A provider's query (is_real_transfer) asks after the walk.
        if kind == MoveKind::Transfer
            && pl.path.size() == 0
            && !pl.elem
            && src == self._tu.strip_parens(e)
            && self._same_type(dest, e->type_) {
            record_real_transfer(self.sc, e, pl.d)
            self._disarm_site(pl.d, e, false)
        } else if kind == MoveKind::Transfer && pl.path.size() > 0 && !pl.elem {
            self._part_site(pl, e, dest)
        }

        var mp = MovedPart()
        mp.kind  = kind
        mp.site  = e
        mp.d     = pl.d
        mp.path  = pl.path.copy()
        mp.shown = pl.shown.copy()
        mp.segs  = pl.segs
        mp.at    = e->range
        mp.how   = how.copy()
        if pl.elem {
            mp.elem = self._spelled(e)
        }

        self._mark_part(mp)
    }
}
