/// --- The Kairo Project ------------------ Sema/Check/Move/Lifecycle.k --- ///
///
///   MoveCheck, part: storage that may hold no object. `x.finally()` ends a
///   local on its path (Compiler/Spec/Lowering.md#union-storage-locals); a
///   local declared with no initializer whose type has no default starts with
///   no object (delayed initialization); a whole assignment to either is a
///   construction, recorded on the node (AssignOperatorExpr::remake). A read
///   of, or a store into a part of, such a local is an error at the use (SC303E
///   after finally(), SC179E before its first assignment).
///
///   \par Boundary
///     Called by Exprs.k (finally() calls), Assign.k (remakes), Disarm.k (a
///     declared local) and Reads.k (an empty use). Writes
///     VariableDecl::starts_empty, CallExpr::finalize,
///     AssignOperatorExpr::remake, MoveState::moved / ended and the `_ends`
///     rows' end and remake sites.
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

import AST::Context::DeclContext::DeclContextKind
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Optimize::LocalDisposition::{
    disarm_storage_refusal,
    local_has_dtor,
    union_storage_refusal,
}
import Sema::Check::ClassLifecycle::LifecycleTri
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places::MovePlace
import Sema::Check::Move::Reads
import Sema::Check::Move::Scans::WholeAssignScan
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
    move_kind_empty,
}
import Sema::Type::Substitution::Substitution

extend MoveCheck {
    /// The state a whole assignment to `pl` meets, from a move of it
    /// (LocalEnds::move_remade_at): REMAKE_DEAD when a real transfer moved
    /// the whole local on every path, REMAKE_MAYBE when something moved it
    /// on some path, 0 when nothing did (or the storage may hold no object,
    /// which _remake decides). Read before the assignment clears the marks.
    prot fn _move_remake_state(self, const pl: MovePlace) -> u8 {
        if pl.path.size() != 0 || pl.has_ptr || self._st.dead || !self._ends.is_cand(pl.d) {
            return 0
        }

        var w = self._st.index_of(pl.d, "")
        if w == usize::MAX {
            if self._st.is_disarmed(pl.d) {
                self._ends.spoil(pl.d)
            }

            return 0
        }

        if move_kind_empty(self._st.moved[w].kind) {
            return 0
        }

        return if (self._st.is_disarmed(pl.d)) => (Expressions::REMAKE_DEAD)
               else => Expressions::REMAKE_MAYBE
    }

    /// Whether the local `vd`, declared by a statement of the innermost
    /// open block, starts with no object in it
    /// (VariableDecl::starts_empty, written here on every check): `var x:
    /// T` with no initializer whose type has no default
    /// (Substitution::why_no_default), which a whole assignment somewhere
    /// in its scope builds (`x = e`). Its storage is then flagged union
    /// storage that starts empty, the assignment a construction (_remake),
    /// and a use on a path that has not assigned it an error at the use
    /// (_unbuilt_use). A local no statement of its scope assigns starts
    /// empty and is never built (VariableDecl::never_built): EmitIR gives
    /// it no storage, so the union's limits don't apply to it. InitCheck
    /// keeps the error at the declaration, assigned or not, for a `const`,
    /// a C-style `for`'s variable, a local of a `finally` body, of a
    /// script's top-level statements, or of a constructor, an `eval`,
    /// constexpr or `async` body, whose locals keep plain storage
    /// (_fn_refusal, _bodies); and for an assigned one whose storage
    /// cannot be the union (disarm_storage_refusal: a fixed-size array,
    /// among others) or whose type is only forward-declared. So does one
    /// WholeAssignScan refuses: assigned in a `finally` body or through
    /// parentheses.
    prot fn _delays_init(self, vd: *VariableDecl) -> bool {
        vd->starts_empty = false
        vd->never_built  = false
        if vd->init != &null
            || vd->is_poisoned()
            || vd->is_const()
            || vd->type_ == &null
            || unwrap!(vd->type_)->canonical == &null {
            return false
        }

        if self._for_init
            || self._fin_depth > 0
            || self._bodies == 0
            || self._body_refusal.size() > 0
            || self._open.is_empty() {
            return false
        }

        var *t? = unwrap!(vd->type_)->canonical
        if Substitution(self.sc).why_no_default(t).is_empty() {
            return false
        }

        var scan = WholeAssignScan()
        scan.d = vd
        scan.dyn()->dispatch_stmt(self._open[self._open.size() - 1])
        if scan.refused {
            return false
        }

        // nothing builds it: no storage is emitted, so the union's limits
        // below don't apply, and every use is _unbuilt_use's error
        if !scan.found {
            vd->starts_empty = true
            vd->never_built  = true
            return true
        }

        if disarm_storage_refusal(vd).size() > 0 {
            return false
        }

        var *rd? = self._tu.record_decl(canon_unqual(t))
        if rd != &null && self.sc->only_forward(rd) {
            return false
        }

        vd->starts_empty = true
        return true
    }

    /// `x.finally()` (Compiler/Spec/Lowering.md#union-storage-locals): the
    /// receiver is a local this body declares whose destructor is
    /// non-trivial, and the call ends it on this path (a MoveKind::Finalize
    /// part, and `ended`). What the call does is decided on its first visit,
    /// a dead path's included: EmitIR emits the call wherever it is written.
    /// A local moved (or partly moved) on a path that reaches the call is
    /// used after the move, SC052E as for a read: a move is destructive, so
    /// no object may be there to destroy.
    prot fn _finally_call(self, n: *Expressions::CallExpr) {
        if n->is_poisoned() {
            return
        }

        var *ce = cast<ChainExpr>(unwrap!(self._tu.strip_parens(n->callee)))
        var *ni = cast<NamedIdentExpr>(unwrap!(self._tu.strip_parens(ce->base)))
        var *d? = ni->resolved_decl
        if d == &null {
            return
        }

        var name = self.sc->ctx->get_spelling(ni->name)
        if n->finalize == Expressions::FinalizeKind::Unchecked && !self._finally_legal(n, d, name) {
            return
        }

        if n->finalize != Expressions::FinalizeKind::Ends {
            return
        }

        // Counted on a dead path too: EmitIR writes the call wherever it
        // is, and a call needs the local's union storage.
        self._ends.ended_at_site(d)
        if self._st.dead {
            return
        }

        var fi = self._st.empty_at(d)
        // Not built yet on a path that reaches the call: no object is
        // there to end, as for any use of it.
        if fi != usize::MAX && self._st.moved[fi].kind == MoveKind::Unbuilt {
            self._read_part(ni, d, "", "")
            return
        }

        if fi != usize::MAX {
            var at = self._st.moved[fi].at
            var b = self.sc->diag->report(
                DiagID::SC304E,
                n->range.start,
                f"'{name}' already finalized",
            )

            b.first(n->range)
            b.note(
                DiagCode(DiagID::SC304N),
                at.start,
                f"'{name}' was finalized here, on a path that reaches this call",
            )->child_first(at)
            b.emit()
            n->poison()
            self.n_errored += 1
            return
        }

        if self._st.overlap_of(d, "") != usize::MAX {
            self._read_part(ni, d, "", "")
            return
        }

        // Ended supersedes moved: a mark of another kind (an instance's move)
        // says nothing once the object is destroyed.
        var i: usize = 0
        while i < self._st.moved.size() {
            if self._st.moved[i].d == d {
                self._st.moved.remove(i)
                continue
            }

            i += 1
        }

        // A stored call result's link (CondLink) over a part of `d` says
        // which outcome moved it; ended, no outcome is left to say.
        var li: usize = 0
        while li < self._st.links.size() {
            var mentions = false
            for var k: usize = 0; k < self._st.links[li].parts.size(); ++k {
                if self._st.links[li].parts[k].d == d {
                    mentions = true
                }
            }

            if mentions {
                self._st.links.remove(li)
                continue
            }

            li += 1
        }

        var mp = MovedPart()
        mp.d     = d
        mp.path  = ""
        mp.shown = name.copy()
        mp.at    = n->range
        mp.how   = "by finally()"
        mp.kind  = MoveKind::Finalize
        self._st.moved.push(mp)
        if !self._st.is_ended(d) {
            self._st.ended.push(d)
        }
    }

    /// Decides what `finally()` on `d` does (CallExpr::finalize: Ends or
    /// NoEffect), or reports why it cannot run and poisons the call.
    priv fn _finally_legal(self, n: *Expressions::CallExpr, d: *Decl, const name: string) -> bool {
        var *v?      = dyn_cast<VariableDecl>(d)
        var not_here = ""
        if isa<ParamDecl>(d) {
            not_here = if (cast<ParamDecl>(
                           d,
                       )->is_self) => ("it is 'self', which its owner destroys")
                       else => "it is a parameter, which the caller destroys"
        } else if v == &null {
            not_here = "it is not a variable"
        } else if v->is_static() || v->is_thread || v->is_eval() {
            not_here = "it has static storage, destroyed when the program ends"
        } else if !self._ends.has(d) {
            var *dc? = d->semantic_dc
            var local = dc == &null
                || dc->is_function()
                || dc->dc_kind == DeclContextKind::Block
                || dc->dc_kind == DeclContextKind::Lambda
            not_here = if (local) => ("it is not declared by a 'var' or 'const' statement of this body (a closure's enclosing function, or a pattern, destroys it)")
                       else => "it is a global, destroyed when the program ends"
        }

        if not_here.size() > 0 {
            var b = self.sc->diag->report(
                DiagID::SC305E,
                n->range.start,
                f"finally() has no effect on '{name}'; {not_here}",
            )

            b.first(n->range)
            b.note(d->range.start, f"'{name}' is declared here")->child_first(
                d->range,
            )

            b.emit()
            n->poison()
            self.n_errored += 1
            return false
        }

        var unsup = ""
        if self._fin_depth > 0 {
            unsup = "a call inside a 'finally' block is not supported yet"
        } else if self._fn != &null && self._fn->is_eval() {
            unsup = "a local of an 'eval fn' is not supported yet"
        } else if self._ends.refusal_of(d).size() > 0 {
            unsup = self._ends.refusal_of(d) + ", which is not supported yet"
        } else if union_storage_refusal(unwrap!(v)).size() > 0 {
            unsup = union_storage_refusal(unwrap!(v)) + ", which is not supported yet"
        }

        var has = local_has_dtor(self.sc, unwrap!(v))
        // A type that depends on a generic parameter is decided per instance:
        // the union storage is valid for every T, and a trivially destroyed
        // instance runs nothing (no SC305W: the body is checked once).
        if has == LifecycleTri::Unknown
            && unwrap!(v)->type_ != &null
            && (unwrap!(unwrap!(v)->type_)->canonical == &null || unwrap!(unwrap!(unwrap!(v)->type_)->canonical)->is_dependent()) {
            has = LifecycleTri::Yes
        }

        if unsup.size() == 0 && has == LifecycleTri::Unknown {
            unsup = f"its type '{self._tu.str(unwrap!(v)->type_)}' is not known, which is not supported yet"
        }

        if unsup.size() > 0 {
            var b = self.sc->diag->report(
                DiagID::SC116E,
                n->range.start,
                f"finally() on '{name}': {unsup}",
            )

            b.first(n->range)
            b.emit()
            n->poison()
            self.n_errored += 1
            return false
        }

        if has == LifecycleTri::No {
            var b = self.sc->diag->report(
                DiagID::SC305W,
                n->range.start,
                f"finally() has no effect on '{name}'; its type '{self._tu.str(unwrap!(v)->type_)}' is trivially destroyed",
            )

            b.first(n->range)
            b.emit()
            n->finalize = Expressions::FinalizeKind::NoEffect
            return true
        }

        n->finalize = Expressions::FinalizeKind::Ends
        return true
    }

    /// `x = e` with `pl` the whole local `x` of this body: an assignment
    /// revives a finalized local as it revives a moved-from one, but the
    /// storage holds no object, so it is a construction (the old value's
    /// destructor and `op =` do not run). The first assignment of a local
    /// declared with no object (MoveKind::Unbuilt) is the same
    /// construction. The states it is reached in are
    /// recorded on the node (AssignOperatorExpr::remake); maybe dead is
    /// legal, decided at run time by the `live` flag (LocalEnds::settle).
    /// After a move instead (`moved`, _move_remake_state) the states are
    /// kept on the local's row, for settle to write once it knows whether
    /// the moves are disarmed. False for anything else: a write to a part
    /// of a finalized or unbuilt local stays an error.
    ///
    /// In a `finally { }` body neither construction can be written: the
    /// body is a guard's destructor that reaches the local through a
    /// pointer to its object, with no `live` flag in reach. After a move
    /// the local's moves stay plain instead (spoil), so the moved-from
    /// object is there and `op =` runs on it; after `finally()` no object
    /// is there for an `op =`, so that is SC116E.
    prot fn _remake(self,
                    asn:      *Expressions::AssignOperatorExpr,
                    const pl: MovePlace,
                    moved:    u8) -> bool {
        if pl.path.size() != 0 || pl.has_ptr || !self._ends.has(pl.d) {
            return false
        }

        var fi = self._st.empty_at(pl.d)
        if fi == usize::MAX && !self._st.dead && moved != 0 {
            if self._fin_depth > 0 {
                self._ends.spoil(pl.d)
            }

            self._ends.move_remade_at(pl.d, asn, moved)
            return true
        }

        if fi == usize::MAX || self._st.dead {
            asn->remake = asn->remake | Expressions::REMAKE_LIVE
            return fi == usize::MAX
        }

        if self._fin_depth > 0 {
            self._remake_in_finally(asn, self._st.moved[fi])
        } else {
            asn->remake = asn->remake | (if (self._st.is_ended(pl.d)) => (Expressions::REMAKE_DEAD)
                                         else => Expressions::REMAKE_MAYBE)
            self._ends.remade_at(pl.d, asn)
        }

        self._st.moved.remove(fi)
        var k: usize = 0
        while k < self._st.ended.size() {
            if self._st.ended[k] == pl.d {
                self._st.ended.remove(k)
                continue
            }

            k += 1
        }

        return true
    }

    /// `asn`, a whole assignment to the local `mp` names, in a `finally {
    /// }` body on a path where `finally()` may have ended it (_remake):
    /// SC116E, once, though the body is walked at every exit of its block.
    priv fn _remake_in_finally(self, asn: *Expressions::AssignOperatorExpr, const mp: MovedPart) {
        if asn->is_poisoned() {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            asn->range.start,
            f"assigning '{mp.shown}' after finally() ended it: an assignment inside a 'finally' block that builds the local again is not supported yet",
        )

        b.first(asn->range)
        b.note(
            mp.at.start,
            f"'{mp.shown}' was finalized here, on a path that reaches the 'finally' block",
        )->child_first(mp.at)
        b.emit()
        asn->poison()
        self.n_errored += 1
    }

    /// A read of, or a store into a part of, `n` while its storage may
    /// hold no object (`mp`, move_kind_empty): after a `finally()`, or
    /// before its first assignment. The caller keeps it to one per binding
    /// (MoveState::reported).
    prot fn _empty_use(self, n: *NamedIdentExpr, const mp: MovedPart) {
        if mp.kind == MoveKind::Unbuilt {
            self._unbuilt_use(n, mp)
            return
        }

        self._finalized_use(n, mp)
    }

    /// A use of `n` before the local `mp` names is built on every path to
    /// it: SC179E at the use, the declaration and why its type has no
    /// default in the note. Said without "on every path" when no path
    /// builds it (MoveState::ended).
    priv fn _unbuilt_use(self, n: *NamedIdentExpr, const mp: MovedPart) {
        var *v? = dyn_cast<VariableDecl>(mp.d)
        var why = ""
        if v != &null && v->type_ != &null {
            why = Substitution(self.sc).why_no_default(unwrap!(v->type_)->canonical)
        }

        var b = self.sc->diag->report(
            DiagID::SC179E,
            n->range.start,
            if (self._st.is_ended(mp.d)) => (f"'{mp.shown}' is used before it is initialized")
            else => f"'{mp.shown}' is used before it is initialized on every path",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC179N),
            mp.at.start,
            f"'{mp.shown}' is declared here without an initializer, and {why}; assign it on every path before this use, or initialize it here",
        )->child_first(mp.at)
        if v != &null {
            b.insert(v->range.end, " = ...", "initialize it")
        }

        b.emit()
        n->poison()
        self.n_errored += 1
    }

    /// A read of, or a store into, `n` after the `finally()` `mp`: SC303E.
    priv fn _finalized_use(self, n: *NamedIdentExpr, const mp: MovedPart) {
        var b = self.sc->diag->report(
            DiagID::SC303E,
            n->range.start,
            f"use of finalized value '{mp.shown}'",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC303N),
            mp.at.start,
            f"'{mp.shown}' was finalized here; its destructor has run",
        )->child_first(mp.at)
        b.emit()
        n->poison()
        self.n_errored += 1
    }
}
