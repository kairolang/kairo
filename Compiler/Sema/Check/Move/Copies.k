/// --- The Kairo Project --------------------- Sema/Check/Move/Copies.k --- ///
///
///   MoveCheck, part: copies a type cannot make. A transfer that copies a value
///   whose type cannot be copied is SC182E here rather than in clang: a MOVE
///   value out of a place const by its type or root (place_has_const_root:
///   `self.r` in a `const self` method, `p.r` of a `const p`), an element
///   reached through a C++ `T&` (never moved from), a MOVE value reached
///   through a pointer or a reference (Transfers.k), a deleted or
///   constraint-dropped `@copy`, `v[i] = v[j]` of a MOVE element (a move out of
///   `x[i]` is not decided). Four copies the language makes on its own are
///   judged in their parts: `yield` of a const place and a plain `for` binder
///   (Binders.k), the left operand of an `op +` derived from `op +=`
///   (Operands.k), and the elements of a vector, set or map literal
///   (Literals.k).
///
///   \par Boundary
///     Queries and reports: called by Transfers.k and the parts above. Writes
///     nothing but the diagnostics, the poison and `n_errored`.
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

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_is_imported,
    place_has_const_root,
}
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
    FnBodyKind,
    FunctionDecl,
    StorageClass,
    StructDecl,
    TransferKind,
    VariableDecl,
}
import AST::Node::Types::CXXLValueRefType
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Sema::Check::ClassLifecycle::{
    ClassLifecycle,
    LifecycleFacts,
    LifecycleTri,
    cannot_move,
    lifecycle_of,
}
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Type::BinderBorrow::note_borrowed_binder

extend MoveCheck {
    /// A transfer of an lvalue of a record that cannot be copied: an
    /// imported C++ one whose copy constructor is deleted
    /// (`var o = llvm::outs()`, `take(get_nc())`), a Kairo class whose
    /// `@copy` is `= delete`, or one that declares no transfer and holds a
    /// part that cannot be copied (a `std::mutex` field). clang rejects the
    /// copy at codegen, so Kairo refuses it first (the semantic-independence
    /// rule). A prvalue is elided, never copied, and a reference parameter
    /// takes no transfer, so neither reaches here; a MOVE record moves
    /// (moves_on_pass) and never asks.
    prot fn _uncopyable_place(self, e: *Expr, const how: string) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return false
        }

        // An imported `T&` return types as the reference (the referee is
        // the object copied).
        var *c?  = self._tu.as_value(e->type_)
        var *rd? = self._tu.record_decl(c)
        if rd == &null || self._tu.is_tuple(c) {
            return false
        }

        var *facts = lifecycle_of(self.sc)->facts_of(rd)
        if facts->copyable != LifecycleTri::No {
            return self._dropped_copy_place(e, c, rd, how)
        }

        // `a = b` of a record with no `op =` at all is ClassLifecycle's
        // SC071E ("its transfer constructor is deleted", a part that cannot
        // be assigned): not twice. Only where that pass reports: a
        // constructor's own-field write may build the field (ci_init, not
        // known yet), and a `T?` or a converting `op =` assigns another type.
        if self._assigning != &null
            && lifecycle_of(self.sc)->assign_refused_here(self._fn, unwrap!(self._assigning)) == rd {
            return false
        }

        // A Kairo record's deleted `@copy` is where the fix goes.
        var *del? = self._deleted_transfer_ctor(rd, TransferKind::Copy)
        if del != &null {
            var kb = self.sc->diag->report(
                DiagID::SC182E,
                e->range.start,
                f"cannot copy a value of type '{self._tu.str(c)}': {facts->why_not_copyable}",
            )

            kb.first(e->range)
            self._offer_copy(&kb, e)
            kb.note(del->range.start, "the copy constructor is deleted here")->child_first(
                del->range,
            )

            kb.emit()
            e->poison()
            self.n_errored += 1
            return true
        }

        // A generic body's copy of a dependent Kairo record (`var y = w`,
        // `w: Wrap<T>`) is the pattern's stand-in for whatever each instance
        // does: one that cannot copy is reported per instance
        // (InstanceEntry::copy_denied), never here.
        if !decl_is_imported(rd)
            && c != &null
            && (unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent()) {
            return false
        }

        // A Kairo record that cannot be copied, reached through a C++ `T&`
        // (an imported container's element, `cv[0]`, or a `*it`): MoveCheck
        // moves only out of storage it tracks, never out of a reference, so
        // the transfer stays a copy; the reason names the reference.
        if !decl_is_imported(rd) && self._is_lref(e->type_) {
            return self._no_copy(
                e,
                f"'{self._spelled(x)}' is a reference into storage this code does not own (a C++ 'T&'), which is never moved from, so the transfer {how} copies it",
            )
        }

        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"cannot copy a value of type '{self._tu.str(c)}': {facts->why_not_copyable}",
        )

        b.first(e->range)
        self._offer_copy(&b, e)
        b.note(rd->range.start, type_declared_here())->child_first(rd->range)
        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// A copy of a Kairo record that copies only from a non-const source
    /// that is not a temporary (ClassLifecycle::mutable_source_copy: a
    /// `@copy` whose `other` is not const, C++ `X(X&)`, and no move): from a
    /// const place, from a temporary that is assigned (the derived `op =`
    /// takes `X&`; a temporary that initializes is built in place and never
    /// copied), or, with `returned`, a returned local or by-value
    /// parameter, which C++ treats as an rvalue. SC302E with the `const`
    /// fix at the constructor. True when reported.
    prot fn _mutable_copy_place(self, e: *Expr?, const how: string, returned: bool) -> bool {
        if e == &null || e->is_poisoned() {
            return false
        }

        var *x? = self._tu.strip_parens(e)
        var *c? = self._tu.as_value(e->type_)
        if x == &null || c == &null || c->is_dependent() || self._tu.is_tuple(c) {
            return false
        }

        var *rd? = self._tu.record_decl(c)
        if rd == &null {
            return false
        }

        var lvalue = x->value_category == Expr::ValueCategory::LValue
        var konst = lvalue
            && (self._const_place(x) || self._const_root(e) || place_has_const_root(x))
        var moved = returned && !konst && self._returned_local(x)
        if !konst && !moved && (lvalue || self._assigning == &null) {
            return false
        }

        var via:   *FieldDecl? = null
        var owner: *Decl?      = null
        var *ctor? = lifecycle_of(self.sc)->mutable_source_copy(
            rd,
            &via,
            &owner,
        )

        if ctor == &null {
            return false
        }

        var *src? = ClassLifecycle::copy_source_param(ctor)
        if src == &null {
            return false
        }

        var ts = self._tu.str(c)
        var cs = self._record_name(owner)
        if cs.is_empty() {
            cs = ts.copy()
        }

        var pn = self.sc->ctx->get_spelling(src->name)
        var cause = f"the copy constructor of '{cs}' takes a non-const '{pn}' (C++ '{cs}({cs}&)'), and '{cs}' has no move constructor"
        if via != &null {
            cause = f"'{ts}' declares no copy constructor and its field '{self.sc->ctx->get_spelling(via->name)}' is a '{cs}', whose copy constructor takes a non-const '{pn}' (C++ '{cs}({cs}&)'), and '{cs}' has no move constructor"
        }

        var msg = ""
        if konst {
            msg = f"cannot copy '{self._spelled(x)}' {how}: it is const, and {cause}"
        } else if moved {
            msg = f"cannot return '{self._spelled(x)}': C++ moves a returned local or by-value parameter, and {cause}"
        } else {
            msg = f"cannot assign a temporary {how}: {cause}"
        }

        var b = self.sc->diag->report(
            DiagID::SC302E,
            e->range.start,
            msg.copy(),
        )

        b.first(e->range)
        b.insert(src->name.range.start, "const ", f"make '{pn}' const")
        b.note(
            src->name.range.start,
            f"the copy constructor of '{cs}' is declared here; with 'const {pn}' it copies from const objects and temporaries too",
        )->child_first(src->name.range)

        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// The name a Kairo class or struct is declared with, or "".
    priv fn _record_name(self, d: *Decl?) -> string {
        if d != &null && isa<ClassDecl>(d) {
            return self.sc->ctx->get_spelling(cast<ClassDecl>(d)->name)
        }

        if d != &null && isa<StructDecl>(d) {
            return self.sc->ctx->get_spelling(cast<StructDecl>(d)->name)
        }

        return ""
    }

    /// A copy of an lvalue of a Kairo generic record whose declared `@copy`
    /// constructor its instance loses to that constructor's `requires`
    /// (`[Mv]`: Vector's copy needs T's, vector.k). ClassLifecycle reads
    /// the declaration, so the type is COPY and the transfer is a copy, but
    /// C++ drops the constructor from the instance and clang rejected the
    /// copy. A class declares one transfer constructor (SC057E), so
    /// such a record has no move to fall back on either. An assignment is
    /// reported too: the derived `op =` is constrained the same way, and no
    /// other check sees it.
    prot fn _dropped_copy_place(self, e: *Expr, c: *Type?, rd: *Decl, const how: string) -> bool {
        if decl_is_imported(rd) || !self._has_constrained_copy(rd) {
            return false
        }

        var dc = ConformanceChecking(self.sc).dropped_copy(c)
        if dc.ctor == &null {
            return false
        }

        var ts = self._tu.str(c)
        var msg = f"cannot copy a value of type '{ts}': its copy constructor's requirements do not hold for it"
        if dc.element != &null {
            var es = self._tu.str(dc.element)
            msg = f"cannot copy a value of type '{ts}': copying it copies each '{es}', and '{es}' cannot be copied"
        }

        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            msg.copy(),
        )

        b.first(e->range)
        b.note(
            e->range.start,
            f"'{ts}' is a copy type, so the transfer {how} copies it, and it has no move to fall back on (its one transfer constructor is '@copy'): take it as a 'const' parameter or through a pointer, or build it in place",
        )

        b.note(dc.ctor->range.start, "the copy constructor is constrained here")->child_first(
            dc.ctor->range,
        )

        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// The facts of the record `t` names (through a C++ reference) when it
    /// definitely cannot be copied; null otherwise, an Unknown included. A
    /// tuple's are its elements' (`tf` holds them).
    prot fn _uncopyable_facts(self,
                              t:  *Type?,
                              tf: *LifecycleFacts,
                              rd: *(*Decl?)) -> *LifecycleFacts? {
        var *c? = self._tu.as_value(t)
        var *r? = self._tu.record_decl(c)
        if c == &null || r == &null || c->is_dependent() {
            return &null
        }

        *rd = r
        var facts: *LifecycleFacts? = null
        if self._tu.is_tuple(c) {
            *tf   = lifecycle_of(self.sc)->facts_of_type(c)
            facts = tf
            *rd   = &null                                   // a tuple is declared nowhere.
        } else {
            facts = lifecycle_of(self.sc)->facts_of(r)
        }

        return if (facts->copyable == LifecycleTri::No) => (facts) else => &null
    }

    /// SC182E at `e`, whose value is copied and cannot be: `why` says why
    /// the copy is the transfer here. False when the type can be copied.
    /// With `offer`, a place whose type copies itself gets the `.copy()`
    /// fix-it (_offer_copy). `bb`: the borrowing binder `e` reads, which
    /// gets its own note (BinderBorrow). `later`: a read of `e` after the
    /// copy, which is why it cannot be a move.
    prot fn _no_copy(self,
                     e:         *Expr,
                     const why: string,
                     offer:     bool                 = true,
                     bb:        *VariableDecl? = null,
                     later:     *Expr?         = null) -> bool {
        var tf             = LifecycleFacts()
        var rd:     *Decl? = null
        var *facts?        = self._uncopyable_facts(e->type_, &tf, &rd)

        if facts == &null {
            return false
        }

        var ts = self._tu.str(self._tu.as_value(e->type_))
        var b = self.sc->diag->report(
            DiagID::SC182E,
            e->range.start,
            f"cannot copy a value of type '{ts}': {facts->why_not_copyable}",
        )

        b.first(e->range)
        b.note(e->range.start, why)
        if offer {
            self._offer_copy(&b, e)
        }

        if bb != &null {
            note_borrowed_binder(self.sc, &b, bb)
        }

        if later != &null {
            b.note(later->range.start, "read again here")->child_first(
                later->range,
            )
        }

        if rd != &null {
            b.note(rd->range.start, type_declared_here())->child_first(
                unwrap!(rd)->range,
            )
        }

        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// `t` is a C++ `T&`, as written or canonical.
    priv fn _is_lref(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        if isa<CXXLValueRefType>(t) {
            return true
        }

        return t->canonical != &null
            && isa_and_present<CXXLValueRefType>(canon_unqual(t->canonical))
    }

    /// Why a value of type `t` cannot be copied, or "" when it can (an
    /// Unknown included): the record's own facts, or a declared `@copy`
    /// whose `requires` the instance does not meet (_dropped_copy_place).
    prot fn _why_no_copy(self, t: *Type?) -> string {
        var tf             = LifecycleFacts()
        var rd:     *Decl? = null
        var *facts?        = self._uncopyable_facts(t, &tf, &rd)
        if facts != &null {
            return facts->why_not_copyable.copy()
        }

        var *c? = self._tu.as_value(t)
        if c == &null
            || rd == &null
            || c->is_dependent()
            || decl_is_imported(rd)
            || !self._has_constrained_copy(rd) {
            return ""
        }

        var dc = ConformanceChecking(self.sc).dropped_copy(c)
        if dc.ctor == &null {
            return ""
        }

        if dc.element == &null {
            return "its copy constructor's requirements do not hold for it"
        }

        var es = self._tu.str(dc.element)
        return f"copying it copies each '{es}', and '{es}' cannot be copied"
    }

    /// `rd` declares a `@copy` constructor with a `requires` clause: the
    /// only shape _dropped_copy_place has to evaluate, checked first so
    /// every other copy skips the evaluation.
    priv fn _has_constrained_copy(self, rd: *Decl?) -> bool {
        var *pd? = self._tu.pattern_of(rd)
        var *cd? = dyn_cast_if_present<ClassDecl>(pd)
        var *sd? = dyn_cast_if_present<StructDecl>(pd)
        var ms: unsafe *FrozenList<*FunctionDecl> = &null
        if cd != &null {
            ms = unsafe &cd->methods
        } else if sd != &null {
            ms = unsafe &sd->methods
        } else {
            return false
        }

        for var i: usize = 0; i < ms->size(); ++i {
            var *m = (*ms)[i]
            if m != &null && m->transfer == TransferKind::Copy && m->requires_clause != &null {
                return true
            }
        }

        return false
    }

    /// SC051E at `e`, a value moved whose type cannot be moved (a
    /// NON_TRANSFER record, or a tuple holding one): the move would need the
    /// deleted constructor, so it is refused here, not left to clang. The
    /// note is at the deleted transfer constructor the type declares, else
    /// at a field that cannot be moved, else at the type. Dependent types
    /// are their instances' (cannot_move). True when reported.
    prot fn _unmovable(self, e: *Expr) -> bool {
        if e->is_poisoned() || !cannot_move(self.sc, e->type_) {
            return false
        }

        var *c?  = self._tu.as_value(e->type_)
        var *rd? = self._tu.record_decl(c)
        if c == &null || rd == &null {
            return false
        }

        // A tuple's facts are its elements' (ClassLifecycle::facts_of_type);
        // its pattern's hang on the parameters.
        var is_tup = self._tu.is_tuple(c)
        var why    = ""
        if is_tup {
            var tf = lifecycle_of(self.sc)->facts_of_type(c)
            why = tf.why_not_movable.copy()
        } else {
            why = lifecycle_of(self.sc)->facts_of(rd)->why_not_movable.copy()
        }

        var b = self.sc->diag->report(
            DiagID::SC051E,
            e->range.start,
            f"cannot move a value of type '{self._tu.str(c)}': {why}",
        )

        b.first(e->range)
        if !is_tup { // a tuple is declared nowhere.
            var *mv? = self._deleted_transfer_ctor(rd, TransferKind::Move)
            var *cp? = self._deleted_transfer_ctor(rd, TransferKind::Copy)
            var *fd? = self._unmovable_field(rd)
            if mv != &null {
                b.note(mv->range.start, "the move constructor is deleted here")->child_first(
                    mv->range,
                )
            } else if cp != &null {
                b.note(
                    cp->range.start,
                    "the copy constructor is deleted here, and a declared copy constructor leaves the type no move constructor",
                )->child_first(cp->range)
            } else if fd != &null {
                b.note(
                    fd->range.start,
                    f"field '{self.sc->ctx->get_spelling(fd->name)}' cannot be moved",
                )->child_first(fd->range)
            } else {
                b.note(rd->range.start, type_declared_here())->child_first(
                    rd->range,
                )
            }
        }

        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// The first instance field of the Kairo class or struct `rd` whose
    /// type cannot be moved, or null.
    priv fn _unmovable_field(self, rd: *Decl) -> *FieldDecl? {
        var *cd? = dyn_cast<ClassDecl>(rd)
        if cd != &null {
            return self._unmovable_field_in(&cd->fields)
        }

        var *sd? = dyn_cast<StructDecl>(rd)
        if sd != &null {
            return self._unmovable_field_in(&sd->fields)
        }

        return &null
    }

    priv fn _unmovable_field_in(self, fields: *FrozenList<*FieldDecl>) -> *FieldDecl? {
        for var i: usize = 0; i < fields->size(); ++i {
            var *f = (*fields)[i]
            // A field's written type is its spelling; the record is its canonical.
            if f != &null
                && f->storage != StorageClass::Static
                && cannot_move(self.sc, self._canon(f->type_)) {
                return f
            }
        }

        return &null
    }

    /// The `@copy ... = delete` (`kind` Copy) or `@move ... = delete` (`kind`
    /// Move) a Kairo class or struct `rd` declares itself, or null (an
    /// imported record, or one that lacks the transfer for another reason:
    /// a field, a base, the other transfer constructor alone).
    priv fn _deleted_transfer_ctor(self, rd: *Decl, kind: TransferKind) -> *FunctionDecl? {
        if decl_is_imported(rd) {
            return &null
        }

        var *cd? = dyn_cast<ClassDecl>(rd)
        if cd != &null {
            return self._deleted_transfer_in(&cd->methods, kind)
        }

        var *sd? = dyn_cast<StructDecl>(rd)
        if sd != &null {
            return self._deleted_transfer_in(&sd->methods, kind)
        }

        return &null
    }

    priv fn _deleted_transfer_in(self,
                                 methods: *FrozenList<*FunctionDecl>,
                                 kind:    TransferKind) -> *FunctionDecl? {
        for var i: usize = 0; i < methods->size(); ++i {
            var *m = (*methods)[i]
            if m != &null && m->transfer == kind && m->body_kind == FnBodyKind::Delete {
                return m
            }
        }

        return &null
    }
}
