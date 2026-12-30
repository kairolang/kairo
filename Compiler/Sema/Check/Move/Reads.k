/// --- The Kairo Project ---------------------- Sema/Check/Move/Reads.k --- ///
///
///   MoveCheck, part: use after move. A moved local or parameter (`self`
///   included), or a part of one, is MOVED-FROM from that point. A later READ
///   that touches it (the part, something inside it, or storage that holds it
///   by value) in the same function body is an error (SC052E); the pointer
///   itself stays readable. An assignment to it, or to something enclosing it,
///   clears it. A move out of an element (`v[i]`) leaves the container
///   moved-from: which element is gone is not tracked. `p[i]` on a pointer is
///   not tracked at all. One error per binding until it is assigned again, and
///   one per use.
///
///   \par Boundary
///     Called by Exprs.k, Assign.k, Conds.k, Closures.k and Lifecycle.k. Writes
///     MoveState::reported and poisons the use; demotes pending moves
///     (Pending.k); a read of storage with no object is Lifecycle.k's error.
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
    isa,
}
import AST::Node::Declarations::{
    FieldDecl,
    VariableDecl,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import Diagnostic::Registry::DiagID
import Sema::Check::GeneratorEscape::GeneratorEscapeCheck
import Sema::Check::Move::Callees
import Sema::Check::Move::Lifecycle
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::{
    MoveKind,
    move_kind_empty,
    path_within,
    read_touches,
}
import Sema::Type::BinderBorrow::refuse_changed_binder

extend MoveCheck {
    /// A read of the place `e` names (`p.a.b`, `*p`): the part it reads
    /// under its binding, not all of it. False, reading nothing, when `e`
    /// is not rooted at a tracked binding or reaches an element (`v[i]`):
    /// the caller walks it then, which reads its container and index.
    prot fn _read_place(self, e: *Expr) -> bool {
        var pl = self._place(e)
        if pl.d == &null || pl.elem {
            return false
        }

        self._read_part(unwrap!(pl.name), pl.d, pl.path, pl.shown)
        return true
    }

    prot fn _read(self, n: *NamedIdentExpr) {
        var *d? = n->resolved_decl
        if d == &null {
            return
        }

        if isa<FieldDecl>(d) { // a field default's sibling, a part of the object
            self._read_place(n)
            return
        }

        self._read_part(n, d, "", "")
    }

    /// `n` reads `d`. A match binder that names the matched value where it is
    /// (_note_placed) names a moved-from one once that value, or what holds
    /// it, was moved: the error of any other change to it.
    priv fn _read_placed(self, n: *NamedIdentExpr, d: *Decl) {
        var *b  = d
        var sub = ""
        while true {
            var it = self._placed_at.find(b as usize as u64)
            if it == self._placed_at.end() {
                return
            }

            var from = self._placed[it->second as usize].copy()
            var pl   = self._place(from.scrut)
            if pl.d == &null
                || !pl.whole
                || pl.elem
                || pl.opaque
                || self._st.was_reported(unwrap!(pl.d)) {
                return
            }

            var path = pl.path.copy()
            if from.path.size() > 0 {
                path = if (path.size() == 0) => (from.path.copy()) else => f"{path}.{from.path}"
            }

            if sub.size() > 0 {
                path = if (path.size() == 0) => (sub.copy()) else => f"{path}.{sub}"
            }

            // A last use waiting to move the value has a read after it.
            if !self._pends(from.scrut) {
                self._demote_pending(unwrap!(pl.d), path, n)
            }

            for var i: usize = 0; i < self._st.moved.size(); ++i {
                var *mp = &self._st.moved[i]
                if mp->d != pl.d
                    || !path_within(path, mp->path)
                    || (mp->kind != MoveKind::Transfer
                        && mp->kind != MoveKind::RefParam
                        && mp->kind != MoveKind::MoveParam
                        && mp->kind != MoveKind::Capture)
                    || mp->site != &null
                        && self._tu.strip_parens(mp->site) == self._tu.strip_parens(
                            from.scrut,
                        ) {
                    continue // the last: a binder of this match took its payload.
                }

                self._st.reported.push(d)
                refuse_changed_binder(
                    self.sc,
                    n,
                    cast<VariableDecl>(d),
                    mp->shown,
                    f"'{mp->shown}' was moved here, {mp->how}",
                    mp->at,
                )

                self.n_errored += 1
                return
            }

            // A match on a binder of an outer one: what that was matched in.
            b   = unwrap!(pl.d)
            sub = path
        }
    }

    /// `n` reads `d`, a local whose defaults may still be in place and keep a
    /// view of a temporary: GeneratorEscapeCheck's error, once a declaration.
    priv fn _read_default(self, n: *NamedIdentExpr, d: *Decl) {
        var key = d as usize as u64
        if !(d in self._st.dead_defaults) || self.sc->dead_defaults.count(key) == 0 {
            return
        }

        self.sc->dead_defaults.erase(key)
        GeneratorEscapeCheck(self.sc).report_read(
            cast<VariableDecl>(d),
            n->range,
        )

        self.n_errored += 1
    }

    /// The transfer that waits is the match's own: a binder of it takes the
    /// payload of `s` (_take_payload).
    priv fn _pends(self, s: *Expr?) -> bool {
        for var i: usize = 0; i < self._st.pend.size(); ++i {
            if self._tu.strip_parens(self._st.pend[i].site) == self._tu.strip_parens(
                s,
            ) {
                return true
            }
        }

        return false
    }

    /// A read of `path` under `d`, through the name `n`; `shown` is the
    /// storage read as source text ("" for the binding itself). An error
    /// when it touches a moved part (read_touches): the part itself,
    /// something inside it, or storage that holds the part by value.
    prot fn _read_part(self,
                       n:           *NamedIdentExpr,
                       d:           *Decl,
                       const path:  string,
                       const shown: string) {
        // A use of a local other than a test of it may change it.
        self._st.drop_link(d)
        if self._st.dead { // unreachable: nothing to say.
            return
        }

        self._demote_pending(d, path, n)
        // One error per USE as well: a loop body's second pass, or a finally
        // body walked once per exit of its block, reaches the same node again
        // after a redeclaration re-armed the binding's report.
        if n->is_poisoned() {
            return
        }

        for var k: usize = 0; k < self._st.spec_unset.size(); ++k {
            var *mp = &self._st.spec_unset[k]
            if mp->d == d && read_touches(mp->path, path) {
                self._keep_spec_read(mp->site, mp->field, n)
            }
        }

        var i = self._st.overlap_of(d, path)
        if i == usize::MAX {
            self._read_placed(n, d)
            self._read_default(n, d)
            return
        }

        // Moved only at an instance that cannot copy it: that instance's
        // error, with this read (_instance_move).
        if self._st.moved[i].kind == MoveKind::Instance {
            self._keep_reuse(self._st.moved[i].site, n)
            return
        }

        // Keyed on the BINDING alone (MoveState::reported): the first read
        // after the move is the error; later reads stay quiet until a
        // reassignment clears it.
        if self._st.was_reported(d) {
            return
        }

        self._st.reported.push(d)

        var mp = self._st.moved[i].copy()
        if mp.kind == MoveKind::Unset {
            self._unset_use(n, mp, path, shown)
            return
        }

        if move_kind_empty(mp.kind) {
            self._empty_use(n, mp)
            return
        }

        var gone = mp.shown.copy()
        var read = if (shown.size() == 0) => (self.sc->ctx->get_spelling(
                       n->name,
                   ))
                   else => shown.copy()
        var part  = !path_within(path, mp.path)
        var taken = gone.copy()
        var msg   = f"'{gone}' is used after being moved"
        if mp.elem.size() > 0 {
            // An element: the container is what is moved-from.
            taken = mp.elem.copy()
            msg   = f"'{gone}' is used after '{taken}' was moved out of it"
            if part {
                msg = f"'{read}' is used after '{taken}' was moved out of its part '{gone}'"
            }
        } else if part {
            msg = f"'{read}' is used after its part '{gone}' was moved"
        }

        var b = self.sc->diag->report(
            DiagID::SC052E,
            n->range.start,
            msg.copy(),
        )

        b.first(n->range)
        b.note(mp.at.start, f"'{taken}' was moved here, {mp.how}")->child_first(
            mp.at,
        )

        // The moved type makes its own copies (`fn copy(const self) -> Self`):
        // the move may have been meant as one.
        if mp.site != &null && self._copies_itself(mp.site) {
            self._copy_fix(
                &b,
                mp.site,
                f"'{taken}' has a 'copy' method: write '{self._copy_text(mp.site)}' here if a copy was meant",
                "copy it instead",
            )
        }

        if mp.has_via {
            b.note(
                mp.via.start,
                if (mp.via_text.size() > 0) => (mp.via_text.copy())
                else => "it is moved here, and not assigned again before the body returns",
            )->child_first(mp.via)
        }

        // A callee made the C++ call, deeper than `via` (the call in the
        // callee) shows: the C++ call gets its own note.
        if mp.cxx_at.is_valid() && !(mp.cxx_at == mp.at) && !(mp.has_via && mp.via == mp.cxx_at) {
            b.note(mp.cxx_at.start, MoveCheck::_strict_cxx_note())->child_first(
                mp.cxx_at,
            )
        }

        b.note(
            n->range.start,
            f"assign a new value to '{gone}' before using it again",
        )

        if mp.into != &null {
            var *p = unwrap!(mp.into)
            var pn = self._tu.param_name(p)
            b.note(
                p->range.start,
                f"a 'const' parameter borrows its argument: where the function only reads '{pn}', declare it 'const {pn}'",
            )->child_first(p->range)
        }

        b.emit()
        n->poison()
        self.n_errored += 1
    }
}
