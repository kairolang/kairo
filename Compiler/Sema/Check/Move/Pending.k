/// --- The Kairo Project -------------------- Sema/Check/Move/Pending.k --- ///
///
///   MoveCheck, part: moves decided after the walk. Two transfers move only if
///   the binding is not read again (PendingMove): one of a value whose category
///   its generic instance decides (`var y = x`, `x: T`), and an expansion
///   `xs...` of a forwarding pack. A later read on any path, the next iteration
///   of a loop included, leaves the earlier one a copy. Neither marks the
///   binding moved-from: the pattern does not know whether the instance is
///   MOVE. Neither moves a binding whose address is taken anywhere in the body
///   (`&x`, `&x.f`, a pointer capture, a C++ `T&` or `@inout` argument, `&a` of
///   a `for` binding over it): a read through that pointer is no read of the
///   binding.
///
///   \par Per instance
///     A transfer of such a value out of storage the body does not own (`*p`,
///     `p->f`, `*f()`, a part of `self` or of a reference parameter) is not
///     pending: it moves at an instance that cannot copy the value and copies
///     at every other (MoveKind::Instance), as the transfer of a MOVE value
///     does in a body that is not generic. A later read of that storage, and a
///     transfer out of a const place, are judged per instance too. So is a
///     transfer of a pack element (`for a in args { one(a) }`), which copies at
///     every instance: one that cannot copy the element reports SC182E. A
///     transfer of an element reached through a pointer or a reference copies
///     too, and one that cannot copy it reports SC373E. A value
///     of a record over the pack (`o: Outcome<i32, E...>`) is no element and is
///     pending like any other.
///
///   \par Boundary
///     Called by Transfers.k, Binders.k, Literals.k, Exprs.k (packs) and
///     Reads.k (_demote_pending, _keep_reuse); settled by run. Writes
///     `_tentative*`, `_demoted`, `_pack_*`, `_reuse_*`, `_derived_read`;
///     SemaContext::move_sites and instance_move_sites.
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

import AST::DeclFacts::place_has_const_root
import AST::ExprFacts::element_base
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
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
    FieldDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types::GenericParamType
import AST::ParamMode::ParamMode
import Sema::Check::ClassLifecycle::instance_decides
import Sema::Check::Move::Disarm
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Places::MovePlace
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
    PendingMove,
    path_overlaps,
}
import Sema::Check::Move::Transfers

extend MoveCheck {
    /// A transfer of a value whose category its generic instance decides
    /// (`var y = x` with `x: T`): MOVE for `relay<Str>`, COPY for
    /// `relay<i32>`, and one C++ template body serves both. It is cast to
    /// `T&&` when nothing reads the binding again (PendingMove), which moves
    /// a MOVE instance and, at a COPY instance's last use, moves where the
    /// copy could not be observed (Doc: Ownership, COPY types). Left a copy
    /// when it is read again. The pattern does not know the category
    /// (ClassLifecycle, Unknown), so it marks nothing; the read is kept with
    /// the site (_demote_pending) and an instance that cannot copy the value
    /// reports the use after move (ConformanceChecking::_check_reuse).
    /// Bindings only: a part of `self` or of a pointee is never moved from.
    ///
    /// `real`: the site is a real transfer of the whole value into its own
    /// type wherever it moves (a by-value pass, an initialization, an
    /// assignment). A pending move of a parameter's row is then a site the
    /// row counts (LocalEnds::moved_at), and on a live path the parameter
    /// joins the must-set as a MOVE value's real transfer does.
    ///
    /// `copies`: the site fills a by-value slot, so an instance that cannot
    /// copy the value has nothing but a move to fill it with.
    prot fn _dependent_transfer(self, e: *Expr, real: bool = false, copies: bool = true) {
        if self._st.dead {
            return
        }

        if e->type_ == &null {
            self._untyped_transfer(e)
            return
        }

        var *x? = self._tu.strip_parens(e)
        if x == &null || isa<Expressions::PackExpansionExpr>(x) {
            return
        }

        if x->value_category != Expr::ValueCategory::LValue {
            return
        }

        var *c? = canon_unqual(e->type_)
        if c == &null || !c->is_dependent() && !c->is_instantiation_dependent() {
            return
        }

        // An element of a pack (`for a in args`) is copied at every
        // instance: EmitIR's per-element lambda has no `T` to spell a `T&&`
        // with. An instance that cannot copy the element is told so there
        // (_instance_copy).
        if self._names_pack_element(c) {
            self._instance_copy(e)
            return
        }

        if !instance_decides(self.sc, c) {
            return
        }

        // `unwrap!(x)` takes the payload out of `x`, as in _mark.
        var *src = unwrap!(self._unwrapped(x))

        // A const place is copied at every instance; one that cannot copy
        // the value is told so there (_instance_copy).
        if self._const_place(x) || self._const_root(src) || place_has_const_root(src) {
            self._instance_copy(e)
            return
        }

        var pl = self._place(src)
        // `*f()`, `(p + i)->f`: what a pointer no binding names points at.
        if pl.d == &null && self._unnamed_pointee(src) {
            self.sc->instance_move_sites.insert(e as usize as u64)
            return
        }

        // An element reached through a pointer or a reference is moved out at
        // no instance, as for a type that is not generic: one that cannot copy
        // it reports SC373E. The element's base, a part of the site and so no
        // later read of it, tells ConformanceChecking which report is due.
        var *base? = element_base(src)
        if base != &null
            && (if (pl.d == &null) => (self._reached_through(src)) else => pl.has_ptr) {
            if copies {
                self._keep_reuse(e, unwrap!(base))
            }

            return
        }

        if pl.d == &null || !pl.whole || pl.elem {
            return
        }

        // Storage the body does not own (a pointee, a part of `self`, of a
        // parameter that refers to the caller's object) is never this
        // body's last use to take: it moves only where it must.
        if pl.has_ptr {
            self._instance_move(e, pl)
            return
        }

        var *d? = pl.d
        if !isa<ParamDecl>(d) && !isa<VariableDecl>(d) { // a field default's sibling
            self._instance_move(e, pl)
            return
        }

        if isa<ParamDecl>(d) {
            var *pd = cast<ParamDecl>(d)
            if pd->is_self || pd->mode != ParamMode::Value && pd->mode != ParamMode::Move {
                self._instance_move(e, pl)
                return
            }
        }

        // A binder that borrows at an instance that cannot copy it is never
        // moved from: it copies, and that instance is told it cannot.
        if isa<VariableDecl>(d) && cast<VariableDecl>(d)->borrow_inst {
            self._instance_copy(e)
            return
        }

        self._pend_last_use(e, unwrap!(d), pl, real && src == x)
    }

    /// `e`, a place rooted at no tracked binding, is what a pointer points
    /// at (`*f()`) or a field of it (`(p + i)->f`, `(*f()).a.b`).
    priv fn _unnamed_pointee(self, e: *Expr) -> bool {
        var *x? = self._tu.strip_parens(e)
        if isa_and_present<Expressions::UnaryOperatorExpr>(x) {
            return self._is_deref(cast<Expressions::UnaryOperatorExpr>(unwrap!(x)))
        }

        var *c? = dyn_cast_if_present<ChainExpr>(x)
        if c == &null || c->base == &null {
            return false
        }

        var *cur?   = unwrap!(c->base)->type_
        var through = false
        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st  = c->steps.get(i)
            var *fd? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
            if fd == &null || fd->is_static() {
                return false
            }

            if st->access_kind == ChainExpr::AccessKind::Arrow {
                if cur == &null || self._tu.pointee(cur) == &null {
                    return false
                }

                through = true
            } else if st->access_kind != ChainExpr::AccessKind::Dot {
                return false
            }

            cur = st->resolved_type
        }

        return through || self._unnamed_pointee(unwrap!(c->base))
    }

    /// The pending moves once every body is walked: a pack expansion whose
    /// pack has its address taken is read again, and each other pending
    /// site that no read demoted, out of a binding whose address is not
    /// taken, moves.
    prot fn _settle_pending(self) {
        for var i: usize = 0; i < self._pack_sites.size(); ++i {
            if self._addr.count(self._pack_decl[i] as usize as u64) != 0 {
                cast<Expressions::PackExpansionExpr>(self._pack_sites[i])->reread = true
            }
        }

        for var i: usize = 0; i < self._tentative.size(); ++i {
            var key = (self._tentative[i] as usize as u64)
            if self._addr.count(self._tentative_decl[i] as usize as u64) != 0 {
                continue
            }

            if self._demoted.count(key) != 0 || self.sc->move_sites.count(key) != 0 {
                continue
            }

            // An untyped name (_untyped_transfer) has no `T&&` to spell:
            // its instance decides.
            if self._tentative[i]->type_ == &null {
                self.sc->instance_move_sites.insert(key)
            } else {
                self.sc->move_sites.insert(key)
            }

            self.n_moves += 1
        }
    }

    /// `e`, an expansion `xs...` of a pack parameter, forwards each element
    /// (EmitIR::_pack_expansion), which moves it: pending, so a later read
    /// of the pack (a second expansion, a `for` over it, the same expansion
    /// on a loop's next iteration) leaves this one a plain copy.
    prot fn _pend_pack(self, e: *Expr) {
        var *x? = self._tu.strip_parens(
            cast<Expressions::PackExpansionExpr>(e)->operand,
        )

        if x != &null && isa<NamedIdentExpr>(x) {
            var *d? = cast<NamedIdentExpr>(x)->resolved_decl
            if d != &null && isa<ParamDecl>(d) && self._tracked(d) && !self._st.dead {
                var pm = PendingMove()
                pm.d       = d
                pm.path    = ""
                pm.site    = e
                pm.is_pack = true
                self._st.add_pending(pm)
                self._pack_sites.push(e)
                self._pack_decl.push(d)
            }
        }
    }

    /// `e` waits for the end of the walk: never read again, it is the
    /// binding's last use and moves (run, `_tentative`); read again, it is
    /// demoted to a copy (_demote_pending).
    priv fn _pend_last_use(self, e: *Expr, d: *Decl, const pl: MovePlace, real: bool) {
        var pm = PendingMove()
        pm.d    = d
        pm.path = pl.path.copy()
        pm.site = e
        self._st.add_pending(pm)
        self._tentative.push(e)
        self._tentative_decl.push(d)
        if self._ends.is_dep_param(d) {
            if real && pl.path.size() == 0 {
                self._disarm_site(d, e, false)
            } else {
                self._ends.spoil(d)
            }
        }
    }

    /// _dependent_transfer of a name Sema could not type: a local of a
    /// generic body initialized from what only the instance types (`var t =
    /// T(v)` with no constructor bound, a member call in a `: type` body).
    /// Same last-use rule as a local of type `T`, but with no type to spell
    /// a `T&&` with it commits as an instance move (run): moves at an
    /// instance that cannot copy the value, and at every other is the same
    /// lvalue the bare name is (`__kairo_xfer` returns `T&`), so it copies.
    /// Only a whole plain `var` of this body: a binder, a borrow, a const
    /// or a place reached through a pointer may alias storage the body
    /// does not own.
    priv fn _untyped_transfer(self, e: *Expr) {
        if e->is_poisoned() || !e->is_instantiation_dependent() {
            return
        }

        var *x? = self._tu.strip_parens(e)
        if x == &null
            || !isa<NamedIdentExpr>(x)
            || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        var pl = self._place(e)
        if pl.d == &null || !pl.whole || pl.elem || pl.has_ptr || pl.path.size() != 0 {
            return
        }

        var *vd? = dyn_cast<VariableDecl>(pl.d)
        if vd == &null
            || vd->init == &null
            || vd->storage != StorageClass::Var
            || vd->is_const()
            || vd->borrow_inst
            || vd->moves_payload
            || vd->place_ref {
            return
        }

        if self._const_place(x) || self._const_root(e) || place_has_const_root(x) {
            return
        }

        self._pend_last_use(e, unwrap!(vd), pl, true)
    }

    /// `t` names a type pack as one element (`T` of `for a in args`), as
    /// opposed to a record over the pack (`Outcome<i32, E...>`), whose
    /// pack argument is its expansion and is spelled whole.
    priv fn _names_pack_element(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || !c->contains_unexpanded_pack() {
            return false
        }

        var *r? = dyn_cast<RecordType>(c)
        if r == &null {
            return true
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            var *a? = canon_unqual(r->args[i])
            var *g? = dyn_cast_if_present<GenericParamType>(a)
            if g != &null && g->is_pack && g->element_of == &null {
                continue
            }

            if self._names_pack_element(a) {
                return true
            }
        }

        return r->outer != &null && self._names_pack_element(r->outer)
    }

    /// _dependent_transfer out of storage the body does not own: as the
    /// same transfer of a MOVE value is in a body that is not generic, a
    /// move out of the part, which a later read may not see again, but
    /// only at an instance that cannot copy the value. CopyMoveLowering
    /// casts the site so (SemaContext::instance_move_sites): one C++
    /// template moves at that instance and copies at every other. The part
    /// is marked moved (MoveKind::Instance) so a read before it is
    /// assigned again is kept with the site (_read_part) for the instance
    /// check, which reports it as a use after move.
    priv fn _instance_move(self, e: *Expr, const pl: MovePlace) {
        self.sc->instance_move_sites.insert(e as usize as u64)
        var mp = MovedPart()
        mp.kind = MoveKind::Instance
        mp.site = e
        mp.d     = unwrap!(pl.d)
        mp.path  = pl.path.copy()
        mp.shown = pl.shown.copy()
        mp.segs  = pl.segs.copy()
        mp.at    = e->range
        self._mark_part(mp)
    }

    /// A transfer that copies at every instance (a const place): kept with
    /// itself as the read (_reuse_site), so an instance that cannot copy
    /// the value reports the copy (ConformanceChecking::_reuse_in) rather
    /// than leave it to clang.
    priv fn _instance_copy(self, e: *Expr) {
        self._keep_reuse(e, e)
    }

    /// `read` follows `site`, a transfer whose instance decides whether it
    /// moved; once per site.
    prot fn _keep_reuse(self, site: *Expr?, read: *Expr) {
        for var r: usize = 0; r < self._reuse_site.size(); ++r {
            if self._reuse_site[r] == site {
                return
            }
        }

        self._reuse_site.push(unwrap!(site))
        self._reuse_read.push(read)
        self._reuse_decl.push(&null)
    }

    /// A read of `path` under `d`: every pending transfer out of storage
    /// it overlaps was not the last use, so it stays a copy.
    /// `at` is the read, kept with the site for the instance check
    /// (_reuse_site): at a MOVE instance the read is a use after move.
    prot fn _demote_pending(self, d: *Decl, const path: string, at: *Expr?) {
        var k: usize = 0
        while k < self._st.pend.size() {
            var pm = self._st.pend[k].copy()
            if pm.d != d || !path_overlaps(pm.path, path) {
                k += 1
                continue
            }

            var seen = false
            for var r: usize = 0; r < self._reuse_decl.size(); ++r {
                if self._reuse_decl[r] == d {
                    seen = true
                }
            }

            if pm.is_derived {
                if at != &null && self._derived_read.count(pm.site as usize as u64) == 0 {
                    self._derived_read[pm.site as usize as u64] = at as usize as u64
                }
            } else if !seen && at != &null {
                self._reuse_site.push(pm.site)
                self._reuse_read.push(at)
                self._reuse_decl.push(d)
            }

            if pm.is_pack {
                cast<Expressions::PackExpansionExpr>(pm.site)->reread = true
            } else {
                self._demoted.insert(pm.site as usize as u64)
            }

            self._st.pend.remove(k)
        }
    }
}
