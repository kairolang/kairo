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
import AST::Context::InstantiationRegistry::SpecUnsetRead
import AST::DeclFacts::{
    holds_unset_fields,
    representative,
}
import AST::ExprFacts::callee_expr_decl
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    ParamDecl,
    StructDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::LocalDisposition::{
    disarm_storage_refusal,
    local_has_dtor,
    union_storage_refusal,
}
import Sema::Check::ClassLifecycle::LifecycleTri
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places::MovePlace
import Sema::Check::Move::Reads
import Sema::Check::Move::Scans::{
    NameScan,
    WholeAssignScan,
}
import Sema::Check::Move::State::{
    MoveKind,
    MovedPart,
    move_kind_empty,
    path_within,
}
import Sema::Type::Substitution::{
    Substitution,
    UnsetParts,
}
import Support::NullAddr::is_null_addr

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
    /// parentheses. `= default` asks for the object where it is written, so
    /// no later assignment can stand in for a default the type lacks
    prot fn _delays_init(self, vd: *VariableDecl) -> bool {
        vd->starts_empty = false
        vd->never_built  = false
        if vd->init != &null
            || vd->default_init.is_valid()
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

        // a record that leaves a field with no value to assume unset is
        // built: delayed init follows that field instead (_mark_unset). A
        // type parameter no bound gives a default has none either, as a
        // generic body is judged by its bounds, once; an `eval if` branch is
        // left to the instance it is taken in.
        var *t? = unwrap!(vd->type_)->canonical
        var s   = Substitution(self.sc)
        if (self._eval_if > 0 || s.why_param_no_default(t).is_empty())
            && s.why_no_default_leaving_unset(t).is_empty() {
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
            self._warn_never_set(vd)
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

    /// SC001W at the declaration of `vd`, a local that starts with no object,
    /// when nothing in its scope assigns it (_delays_init) and nothing names
    /// it either: it can never hold an object. A name is a use, which is
    /// SC179E there (_unbuilt_use) and no warning here. Only a type parameter
    /// no bound gives a default is warned; any other type with no default
    /// (a `bool`, a safe pointer) is accepted as it is. Once per local, as a
    /// loop body is walked twice.
    priv fn _warn_never_set(self, vd: *VariableDecl) {
        if self._never_set.count(vd as usize as u64) != 0
            || Substitution(self.sc).why_param_no_default(
                unwrap!(vd->type_)->canonical,
            ).is_empty() {
            return
        }

        self._never_set.insert(vd as usize as u64)
        var scan = NameScan()
        scan.d = vd
        scan.dyn()->dispatch_stmt(self._open[self._open.size() - 1])
        if scan.found {
            return
        }

        var nm = self.sc->ctx->get_spelling(vd->name)
        var b = self.sc->diag->report(
            DiagID::SC001W,
            vd->name.range.start,
            f"'{nm}' is declared without an initializer, and nothing assigns or uses it",
        )

        b.first(vd->name.range)
        b.emit()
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
            var s = Substitution(self.sc)
            why = s.why_param_no_default(unwrap!(v->type_)->canonical)
            if why.is_empty() {
                why = s.why_no_default(unwrap!(v->type_)->canonical)
            }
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

    /// `d` is a local whose fields delayed init follows from its
    /// construction to their first read: one with no static storage
    /// (holds_unset_fields). Its marks live in the walk's state like a
    /// move's, so a join keeps a field unset on either path unset.
    prot fn _tracks_unset(self, d: *Decl?) -> bool {
        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v == &null || !holds_unset_fields(v) {
            return false
        }

        // a closure's by-pointer capture: a field it leaves unset would be
        // the enclosing body's, which this walk does not reach
        for var i: usize = 0; i < self._caps.size(); ++i {
            if self._caps[i] == d {
                return false
            }
        }

        return true
    }

    /// The Kairo record behind `t` whose implicit default construction or
    /// braces may leave a field unset: it declares no constructor and is
    /// not a tuple. Null otherwise.
    priv fn _unset_record(self, t: *Type?) -> *Decl? {
        var *rd? = self._tu.default_record(t)
        if rd == &null || self._tu.is_tuple_decl(rd) || self._tu.declares_ctor(unwrap!(rd)) {
            return &null
        }

        return rd
    }

    /// `e` is `R()` of a record that declares no constructor: its implicit
    /// default constructor, which may leave a field unset.
    priv fn _implicit_default_call(self, e: *Expr) -> bool {
        var *ce? = dyn_cast<Expressions::CallExpr>(e)
        if ce == &null
            || ce->args.size() != 0
            || ce->ctor_decl != &null
            || is_null_addr(ce->callee) {
            return false
        }

        var *cd? = callee_expr_decl(ce->callee)
        return (isa_and_present<ClassDecl>(cd) || isa_and_present<StructDecl>(cd))
            && self._unset_record(e->type_) != &null
    }

    /// What the braces `e` leave unset of the fields of `rd`, a declaration
    /// that can serve their record type, appended to `s.unset` under
    /// `prefix`. Nothing for a null `rd`.
    priv fn _omitted_parts(self,
                           e:            *Expr,
                           rd:           *Decl?,
                           const prefix: string,
                           @inout s:     Substitution) {
        if rd == &null {
            return
        }

        var fs = s.omitted_fields(e, unwrap!(rd))
        for var i: usize = 0; i < fs.size(); ++i {
            s.collect_unset_field(
                e->type_,
                fs[i],
                prefix.copy() + self.sc->ctx->get_spelling(fs[i]->name),
            )
        }
    }

    /// _omitted_parts of each specialization that may serve an instance of
    /// the braces `e` in place of the declaration they were checked against.
    /// One that declares a constructor needs a default for every field left
    /// out, which the instance checks at the braces (ExtentInstanceCheck). A
    /// field whose type the instance decides is a part whatever it is there.
    priv fn _omitted_by_specs(self, e: *Expr, const prefix: string, @inout s: Substitution) {
        var *checked? = representative(self._tu.default_record(e->type_))
        var ds        = Speller::serving(e->type_, self.sc->instances)
        for var i: usize = 0; i < ds.size(); ++i {
            if ds[i] == checked || self._tu.declares_ctor(ds[i]) {
                continue
            }

            var n0 = s.unset.size()
            self._omitted_parts(e, ds[i], prefix, &s)
            var fs = s.omitted_fields(e, ds[i])
            for var k: usize = 0; k < fs.size(); ++k {
                var *ft? = fs[k]->type_
                if ft != &null && ft->canonical != &null && unwrap!(ft->canonical)->is_dependent() {
                    s.unset.add(
                        prefix.copy() + self.sc->ctx->get_spelling(fs[k]->name),
                        fs[k],
                        "",
                    )
                }
            }

            for var k: usize = n0; k < s.unset.size(); ++k {
                s.unset.by_spec[k] = e
            }
        }
    }

    /// `read` uses the value of `braces` before anything sets `field`, a
    /// field of a specialization they leave out. Kept for the instances that
    /// specialization serves (SemaContext::spec_unset_reads).
    prot fn _keep_spec_read(self, braces: *Expr?, field: *Decl?, read: *Expr) {
        var *f? = dyn_cast_if_present<FieldDecl>(field)
        if braces == &null || f == &null {
            return
        }

        var *kept = &self.sc->spec_unset_reads
        for var i: usize = 0; i < kept->size(); ++i {
            var *k = &(*kept)[i]
            if k->braces == braces && k->field == f && k->read == read {
                return
            }
        }

        kept->push(
            SpecUnsetRead{ braces: unwrap!(braces), field: unwrap!(f), read: read },
        )
    }

    /// What the value `e0` leaves unset, appended to `s.unset` under
    /// `prefix` ("" or "f."): the fields braces leave out, what `R()`
    /// builds from nothing, and the same in braces or `R()` given as a
    /// field of such braces. Each such node is recorded as followed
    /// (`_unset_seen`), so it is not a use at once.
    priv fn _unset_parts(self, e0: *Expr?, const prefix: string, @inout s: Substitution) {
        var *e? = self._tu.strip_parens(e0)
        if e == &null || e->type_ == &null || e->is_poisoned() {
            return
        }

        var braces = isa<Expressions::NamedInitializerExpr>(e)
            || isa<Expressions::AnonInitializerExpr>(e)
        if braces {
            var *rd? = self._unset_record(e->type_)
            self._omitted_parts(unwrap!(e), rd, prefix, &s)
            self._omitted_by_specs(unwrap!(e), prefix, &s)
            self._unset_seen.insert(e as usize as u64)
            if rd == &null {
                return
            }

            var given = if (isa<Expressions::NamedInitializerExpr>(
                            e,
                        )) => (cast<Expressions::NamedInitializerExpr>(e)->fields)
                        else => cast<Expressions::AnonInitializerExpr>(e)->fields
            for var j: usize = 0; j < given.size(); ++j {
                var *fl = given.get(j)
                if fl->value != &null {
                    self._unset_parts(
                        fl->value,
                        prefix.copy() + self.sc->ctx->get_spelling(fl->name) + ".",
                        &s,
                    )
                }
            }

            return
        }

        if self._implicit_default_call(unwrap!(e)) {
            self._unset_seen.insert(e as usize as u64)
            s.collect_unset(e->type_, prefix)
        }
    }

    /// What the declaration `n` leaves unset: what its initializer leaves
    /// (_unset_parts), or what `var n: R` builds from nothing when `R` is a
    /// record that leaves a field unset. Empty for a local whose fields
    /// nothing follows.
    prot fn _local_unset_parts(self, n: *VariableDecl) -> UnsetParts {
        var s = Substitution(self.sc)
        if !self._tracks_unset(n) || n->is_poisoned() {
            return UnsetParts()
        }

        if n->init != &null {
            self._unset_parts(n->init, "", &s)
        } else if !n->starts_empty
            && n->type_ != &null
            && self._unset_record(unwrap!(n->type_)->canonical) != &null
            && !s.collect_unset(unwrap!(n->type_)->canonical, "") {
            // not built: the declaration is InitCheck's error
            return UnsetParts()
        }

        return s.unset
    }

    /// What the value assigned to the place `pl` leaves unset, under the
    /// place's path: `r = R{}` or `r.inner = Inner{}` of a local whose
    /// fields delayed init follows. Empty for any other store.
    prot fn _assign_unset_parts(self, const pl: MovePlace, rhs: *Expr?) -> UnsetParts {
        var s = Substitution(self.sc)
        if !self._tracks_unset(pl.d) || !pl.whole || pl.elem || pl.has_ptr {
            return UnsetParts()
        }

        self._unset_parts(
            rhs,
            if (pl.path.size() == 0) => ("") else => pl.path.copy() + ".",
            &s,
        )

        return s.unset
    }

    /// Each part of `unset` is a field of the local `d` left unset by the
    /// construction at `at`, until a store to it (MoveState::clear).
    prot fn _mark_unset(self, d: *Decl, const unset: UnsetParts, at: SourceRange) {
        if self._st.dead {
            return
        }

        var nm = self._tu.decl_name(d)
        for var i: usize = 0; i < unset.paths.size(); ++i {
            var mp = MovedPart()
            mp.d     = d
            mp.path  = unset.paths[i].copy()
            mp.shown = nm.copy() + "." + unset.paths[i]
            mp.at    = at
            mp.how   = unset.whys[i].copy()
            mp.kind  = MoveKind::Unset
            mp.field = unset.fields[i]
            mp.site  = unset.by_spec[i]
            if mp.site != &null {
                self._st.mark_spec_unset(mp)
                continue
            }

            self._st.mark(mp)
        }
    }

    /// The braces or `R()` `e`, outside a local whose fields delayed init
    /// follows, leave a field unset: the value is used whole where it is
    /// built (an argument, a return, a global's initializer, a field's
    /// default), so that field is read before anything can set it: SC179E
    /// at `e`.
    prot fn _unset_whole_use(self, e: *Expr) {
        if e->is_poisoned() || e->type_ == &null || self._unset_seen.count(e as usize as u64) != 0 {
            return
        }

        var s = Substitution(self.sc)
        if isa<Expressions::NamedInitializerExpr>(e) || isa<Expressions::AnonInitializerExpr>(e) {
            self._omitted_parts(e, self._unset_record(e->type_), "", &s)
            if s.unset.size() == 0 {
                self._omitted_by_specs(e, "", &s)
                for var i: usize = 0; i < s.unset.size(); ++i {
                    self._keep_spec_read(e, s.unset.fields[i], e)
                }

                return
            }
        } else if self._implicit_default_call(e) {
            s.collect_unset(e->type_, "")
        }

        if s.unset.size() == 0 {
            return
        }

        var path = s.unset.paths[0].copy()
        var ty   = self._tu.str(e->type_)
        var b = self.sc->diag->report(
            DiagID::SC179E,
            e->range.start,
            f"this '{ty}' is used before its field '{path}' is set, and {s.unset.whys[0]}; give '{path}' a value here, or build the value in a local and set '{path}' before using it",
        )

        b.first(e->range)
        var *f = s.unset.fields[0]
        b.note(
            DiagCode(DiagID::SC179N),
            f->range.start,
            f"'{self.sc->ctx->get_spelling(f->name)}' is declared here without an initializer",
        )->child_first(f->range)
        b.emit()
        e->poison()
        self.n_errored += 1
    }

    /// A read of the local `n` names, at `path` (`shown` its source text),
    /// that touches the field `mp` left unset by its construction: SC179E at
    /// the read, the construction and the field in the notes. A store to
    /// the field before the read sets it.
    prot fn _unset_use(self,
                       n:           *NamedIdentExpr,
                       const mp:    MovedPart,
                       const path:  string,
                       const shown: string) {
        var read = if (shown.size() == 0) => (self.sc->ctx->get_spelling(
                       n->name,
                   ))
                   else => shown.copy()
        var msg = f"'{mp.shown}' is used before it is set"
        if !path_within(path, mp.path) {
            // the read holds the field: name it from the read's place
            var from = if (path.size() == 0) => (0 as usize) else => path.size() + 1
            msg = f"'{read}' is used before its field '{mp.path[from..]}' is set"
        }

        var b = self.sc->diag->report(DiagID::SC179E, n->range.start, msg)
        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC179N),
            mp.at.start,
            f"'{mp.shown}' is left unset here, and {mp.how}; set it on every path before this use",
        )->child_first(mp.at)
        if mp.field != &null {
            b.note(
                DiagCode(DiagID::SC179N),
                unwrap!(mp.field)->range.start,
                f"'{self._tu.decl_name(mp.field)}' is declared here without an initializer",
            )->child_first(unwrap!(mp.field)->range)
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
