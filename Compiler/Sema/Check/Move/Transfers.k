/// --- The Kairo Project ------------------ Sema/Check/Move/Transfers.k --- ///
///
///   MoveCheck, part: what moves. An argument to a `@move` parameter, whatever
///   its type, and a MOVE value (moves_on_pass) wherever it is transferred:
///   passed to a by-value parameter or a C++ `T&&`, initializing a variable,
///   assigned, or returned when it is not a bare local. A const value cannot be
///   moved from; a temporary is moved by C++ on its own. Each transfer is
///   recorded in SemaContext::move_sites, and CopyMoveLowering casts exactly
///   those to `T&&`: what C++ moves is what this pass counts. A MOVE value
///   reached through a pointer or a reference (`p->f`, `*p`, a reference a call
///   returns) cannot be moved out of (_unowned_move); `std::move(...)` is the
///   explicit hand-off and moves.
///
///   \par Boundary
///     Called by every part that transfers a value. Decides the copy refusals
///     through Copies.k, a generic value's transfer through Pending.k, a match
///     binder's through Patterns.k, and records the move through Marks.k.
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
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::moves_on_pass
import Sema::Check::Move::Closures
import Sema::Check::Move::Copies
import Sema::Check::Move::Marks
import Sema::Check::Move::MoveCheck::MoveCheck
import Sema::Check::Move::Patterns
import Sema::Check::Move::Pending
import Sema::Check::Move::Places
import Sema::Check::Move::Report
import Sema::Check::Move::State::MoveKind
import Sema::Type::BinderBorrow::{
    borrowed_binder_of,
    is_borrowing_binder,
}
import Sema::Type::Conversion::Conversion
import Support::NullAddr::is_null_addr

extend MoveCheck {
    /// A transfer of `e` (passed by value, initialized from, assigned,
    /// returned): a MOVE value moves (Doc: Ownership, Function Parameters).
    /// Only an lvalue is recorded (C++ moves a temporary on its own),
    /// and not a const one, which cannot be moved from. The site goes to
    /// SemaContext::move_sites, where CopyMoveLowering casts it, and the
    /// binding, or the part of it, is moved-from.
    /// `dest` is the type of what the value initializes or is assigned
    /// to, when the caller knows it: only a transfer into the same type is
    /// a real one (MoveKind::Transfer); a converting constructor or `op =`
    /// may take the source by reference.
    prot fn _transfer(self, e: *Expr?, const how: string, dest: *Type? = null) {
        self._transfer_checked(e, how, true, MoveKind::Transfer, dest)
    }

    /// `e`, or the operand of the identity casts around it
    /// (TypeCastExpr::identity): the value a cast that converts nothing is,
    /// so a transfer or a hand-off of the cast is the operand's own.
    prot fn _through_identity(self, e: *Expr?) -> *Expr? {
        var *out? = e
        var *ic? = dyn_cast_if_present<Expressions::TypeCastExpr>(
            self._tu.strip_parens(e),
        )

        while ic != &null && ic->identity {
            out = ic->operand
            ic = dyn_cast_if_present<Expressions::TypeCastExpr>(
                self._tu.strip_parens(out),
            )
        }

        return out
    }

    /// _transfer; `copies` is false when the receiving slot is a reference
    /// (no copy happens, so _uncopyable_place has nothing to reject).
    prot fn _transfer_checked(self,
                              e:         *Expr?,
                              const how: string,
                              copies:    bool,
                              kind:      MoveKind     = MoveKind::Transfer,
                              dest:      *Type? = null) {
        if e == &null || e->is_poisoned() {
            return
        }

        // `x as T` on an x already of type T converts nothing: the transfer
        // is x's own, as in `var t = x`, or a MOVE x reaches the backend as a
        // copy its type does not have
        var *own? = self._through_identity(e)
        if own != e {
            self._transfer_checked(own, how, copies, kind, dest)
            return
        }

        // array viewed as a slice: the view transfers nothing, the array stays
        // live. element_of first so the common case never builds a Conversion.
        // canonical both sides: a binding's dest is its WRITTEN type, which
        // array_views_as never sees through
        var *src? = self._canon(e->type_)
        if self._tu.element_of(src) != &null
            && Conversion(self.sc).array_views_as(unwrap!(src), self._canon(dest)) {
            return
        }

        if kind == MoveKind::UnknownParam {
            self.sc->kept_move_sites.insert(e as usize as u64)
        }

        if !moves_on_pass(self.sc, e->type_) {
            if copies && self._move_fn_copy(e, how) {
                return
            }

            if copies && self._mutable_copy_place(e, how, false) {
                return
            }

            if copies && self._uncopyable_place(e, how) {
                return
            }

            if copies {
                self._deprecated_copy_place(e, how)
            }

            // An untyped value moves only into a by-value parameter of a
            // callee Sema bound, or into a `var`. A callee only the instance
            // resolves may take a C++ `T&` there, which no move binds; a
            // borrow takes no copy to save; every other site (an operand, a
            // destructuring) is left as written.
            if e->type_ == &null
                && (kind == MoveKind::UnknownParam
                    || !copies
                    || self._pass_call == &null && self._init_var == &null) {
                return
            }

            self._dependent_transfer(
                e,
                kind == MoveKind::Transfer && self._same_type(dest, e->type_),
                copies && kind != MoveKind::UnknownParam,
            )

            return
        }

        var *x? = self._tu.strip_parens(e)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        // A value converted by its own `op as` (a vector viewed as a slice)
        // is that method's receiver, read where it is: nothing is
        // transferred, and the binding stays live.
        if self._converted_by_op_as(e) || self._converted_by_op_as(x) {
            return
        }

        // A borrowing match binder moved out of a match that owns its
        // scrutinee takes the payload (_take_payload): this is its move.
        if copies && isa<NamedIdentExpr>(x) && cast<NamedIdentExpr>(x)->resolved_decl != &null {
            var *pb? = dyn_cast_if_present<VariableDecl>(
                cast<NamedIdentExpr>(x)->resolved_decl,
            )

            if is_borrowing_binder(pb) && self._take_payload(unwrap!(pb)) {
                self.sc->move_sites.insert(e as usize as u64)
                self.n_moves += 1
                self._mark(e, how, kind, dest)
                return
            }
        }

        // A const place cannot be moved from, and a MOVE value cannot be
        // copied: a transfer that copies is refused here, not
        // left to clang. `self.r` in a `const self` method and `p.r` of a
        // `const p` are const by their root (place_has_const_root). A slot
        // that only borrows (`copies` false) takes no copy.
        if self._const_place(x) || self._const_root(e) || place_has_const_root(x) {
            var *bb? = borrowed_binder_of(e)
            if copies && bb != &null {
                self._no_copy(
                    e,
                    f"'{self._spelled(x)}' borrows its element, so the transfer {how} cannot move it away, and moving is the only transfer its type has",
                    true,
                    bb,
                )
            } else if copies {
                self._no_copy(
                    e,
                    f"'{self._spelled(x)}' is const, so the transfer {how} cannot move it, and moving is the only transfer its type has",
                )
            }

            return
        }

        if !self._handoff && self._unowned_move(e, x, how) {
            return
        }

        self.sc->move_sites.insert(e as usize as u64)
        self.n_moves += 1
        self._mark(e, how, kind, dest)
    }

    /// A transfer of the MOVE lvalue `x` (`e` unstripped) out of storage
    /// this code reaches through a pointer or a reference (`p->f`, `*p`,
    /// `self.q->f`, a C++ `T&` a call returns): refused with SC182E, since
    /// moving would empty the object for every other reader of it and
    /// nothing tracks it. A local or a by-value parameter moves, as does a
    /// part of one reached without a pointer; `cxx::std::move(...)` is the
    /// explicit hand-off and is never refused. True when reported.
    priv fn _unowned_move(self, e: *Expr, x: *Expr, const how: string) -> bool {
        if self._returned_local(x) {
            return false
        }

        // `unwrap!(p->v)` moves out of `p->v`
        var *src?   = self._unwrapped(x)
        var pl      = self._place(src)
        var through = false
        if pl.d == &null {
            through = self._reached_through(unwrap!(src))
        } else {
            through = pl.has_ptr || pl.deref || pl.opaque || !pl.whole
        }

        if !through {
            return false
        }

        var ts = self._tu.str(self._tu.as_value(e->type_))
        var b = self.sc->diag->report(
            DiagID::SC373E,
            e->range.start,
            f"cannot move a value of type '{ts}' out of '{self._spelled(x)}': it is reached through a pointer or a reference",
        )

        b.first(e->range)
        b.note(
            e->range.start,
            f"the transfer {how} would leave the object moved-from for every other reader of it; copy it, borrow it, or hand it off with 'std::move(...)'",
        )

        self._offer_copy(&b, e)
        self._offer_borrow(&b, e)
        b.emit()
        e->poison()
        self.n_errored += 1
        return true
    }

    /// `x`, a place rooted at no tracked binding, is storage reached
    /// through a pointer or a reference: a dereference, a `->` step, a
    /// subscript of a pointer, or a call (an lvalue call returns a
    /// reference). A global, a static and an `unwrap!` of a local are not.
    prot fn _reached_through(self, x: *Expr) -> bool {
        var *e? = self._tu.strip_parens(x)
        if e == &null {
            return false
        }

        if isa<Expressions::CallExpr>(e) {
            return true
        }

        if isa<Expressions::UnaryOperatorExpr>(e) {
            return self._is_deref(cast<Expressions::UnaryOperatorExpr>(e))
        }

        if isa<Expressions::SubscriptExpr>(e) {
            var *sx = cast<Expressions::SubscriptExpr>(e)
            if is_null_addr(sx->base) || sx->base->type_ == &null {
                return false
            }

            return self._tu.pointee(sx->base->type_) != &null || self._reached_through(sx->base)
        }

        if !isa<ChainExpr>(e) {
            return false
        }

        var *c = cast<ChainExpr>(e)
        for var i: usize = 0; i < c->steps.size(); ++i {
            if c->steps.get(i)->access_kind == ChainExpr::AccessKind::Arrow {
                return true
            }
        }

        return c->base != &null && self._reached_through(unwrap!(c->base))
    }

    /// The borrow fix-it of _unowned_move when `e` is the whole
    /// initializer of a `var` with no written type: `var x = p->f` becomes
    /// `var *x = &p->f`.
    priv fn _offer_borrow(self, b: *DiagBuilder, e: *Expr) {
        var *v? = self._init_var
        if v == &null
            || v->init != e
            || v->storage != StorageClass::Var
            || v->pointer_depth != 0
            || v->nullable_shorthand
            || !v->name.range.end.is_valid()
            || !e->range.start.is_valid() {
            return
        }

        // `x = e` puts at most four characters between the name and the
        // initializer; a written type (`x: T = e`) puts more.
        var gap = e->range.start.raw() as i64 - v->name.range.end.raw() as i64
        if gap < 0 || gap > 4 {
            return
        }

        // A range that starts inside parentheses (`(*p).b`) has no
        // position where `&` takes the whole place.
        var shown = self._spelled(unwrap!(self._tu.strip_parens(e)))
        if shown != self.sc->ctx->get_spelling(e->range) {
            return
        }

        var nm  = self.sc->ctx->get_spelling(v->name)
        var msg = f"borrow it instead: 'var *{nm} = &{shown}'"
        b->note(e->range.start, msg.copy())
        b->child_fix(
            SourceRange(v->name.range.start, v->name.range.start),
            "*",
            "borrow it",
        )

        b->child_fix(
            SourceRange(e->range.start, e->range.start),
            "&",
            "borrow it",
        )
    }

    /// ExprTyper accepted an implicit conversion of `e` through a
    /// conversion operator of its own type (SemaContext::implicit_convs).
    priv fn _converted_by_op_as(self, e: *Expr) -> bool {
        var conv: *FunctionDecl? = self.sc->implicit_conv_of(e)
        if conv == &null {
            return false
        }

        return conv->is_operator && conv->is_method()
    }
}
