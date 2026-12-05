/// --- The Kairo Project --------------------- Sema/Check/Move/Report.k --- ///
///
///   MoveCheck, part: shared diagnostic text. The source text of an expression
///   for a note, the explicit-copy fix-it (`x.copy()`, `(*p).copy()`) where the
///   type copies itself, and SC354W for an implicit copy through a deprecated
///   `@copy` constructor, once a place.
///
///   \par Boundary
///     Called by the parts that report. Writes `_copy_warned` only.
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

import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::isa
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::lifecycle_of
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::Move::MoveCheck::MoveCheck

extend MoveCheck {
    /// The source text of `e`, for a note.
    prot fn _spelled(self, e: *Expr) -> string {
        var text = self.sc->ctx->get_spelling(e->range)
        // A chain whose base is parenthesized (`(*p).b`) has a range that
        // starts inside the parentheses: each `)` with no `(` before it
        // gets its `(` back, outside quoted text.
        var depth: i64   = 0
        var open:  usize = 0
        var quote: u8    = 0
        for var i: usize = 0; i < text.size(); ++i {
            var c = text.data()[i] as u8
            if quote != 0 {
                if c == ('\\' as u8) {
                    ++i
                } else if c == quote {
                    quote = 0
                }
            } else if c == ('"' as u8) || c == ('\'' as u8) {
                quote = c
            } else if c == ('(' as u8) {
                depth += 1
            } else if c == (')' as u8) {
                if depth == 0 {
                    open += 1
                } else {
                    depth -= 1
                }
            }
        }

        var out = ""
        for var k: usize = 0; k < open; ++k {
            out.push('(')
        }

        out += text
        return out
    }

    /// _deprecated_copy for a transfer of the lvalue `e`: a temporary is
    /// built in place and copies nothing.
    prot fn _deprecated_copy_place(self, e: *Expr?, const how: string) {
        if e == &null || e->is_poisoned() || e->type_ == &null {
            return
        }

        var *x? = self._tu.strip_parens(e)
        if x == &null || x->value_category != Expr::ValueCategory::LValue {
            return
        }

        self._deprecated_copy(
            e->range,
            e->type_,
            f"the transfer {how} copies '{self._spelled(x)}'",
            e,
        )
    }

    /// SC354W at `at` when a copy of a `t` runs a `@copy` constructor
    /// marked `@deprecated` (LifecycleFacts::deprecated_copy): the copies
    /// nothing in the source names, which the plain deprecation warning,
    /// reported at a use of the name, never sees. `why` says what copies
    /// here. `src` is the copied expression when `.copy()` after it is the
    /// rewrite, else null. Nothing inside the constructor itself is
    /// reported.
    prot fn _deprecated_copy(self, at: SourceRange, t: *Type?, const why: string, src: *Expr?) {
        if t == &null || !at.is_valid() {
            return
        }

        var *c? = self._tu.as_value(t)
        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return
        }

        var *cu? = canon_unqual(c)
        if unwrap!(cu)->kind != TypeKind::RecordType
            && unwrap!(cu)->kind != TypeKind::NullableType
            && unwrap!(cu)->kind != TypeKind::FixedArrayType {
            return
        }

        var facts  = lifecycle_of(self.sc)->facts_of_type(cu)
        var *ctor? = facts.deprecated_copy
        if ctor == &null {
            return
        }

        if ctor->range.contains(at.start) {
            return
        }

        for var i: usize = 0; i < self._copy_warned.size(); ++i {
            if self._copy_warned[i] == at.start {
                return
            }
        }

        self._copy_warned.push(at.start)
        var ts = self._tu.str(cu)
        var b = self.sc->diag->report(
            DiagID::SC354W,
            at.start,
            f"implicit copy of a '{ts}', whose copy constructor is deprecated",
        )

        b.first(at)
        var *n = b.note(at.end, why)
        if src != &null && facts.deprecated_copy_via.is_empty() && self._copies_itself(src) {
            var *x? = src
            if isa<NamedIdentExpr>(x)
                || isa<ChainExpr>(x)
                || isa<Expressions::CallExpr>(x)
                || isa<Expressions::SubscriptExpr>(x)
                || isa<Expressions::ParenExpr>(x) {
                n->child_fix(
                    SourceRange(at.end, at.end),
                    ".copy()",
                    "copy it explicitly",
                )
            }
        }

        if !facts.deprecated_copy_via.is_empty() {
            b.note(
                at.start,
                f"a copy of a '{ts}' copies {facts.deprecated_copy_via}",
            )
        }

        b.note(
            ctor->range.start,
            "the copy constructor is marked deprecated here",
        )->child_first(ctor->range)

        b.emit()
    }

    /// `e` reads as the receiver of a `.copy()` written after it: a name,
    /// a member, a call, an element or a parenthesized expression. Any other
    /// form (`*p`, `a as T`) binds looser than `.copy()` and is wrapped.
    prot fn _copy_bare(self, e: *Expr) -> bool {
        return isa<NamedIdentExpr>(e)
            || isa<ChainExpr>(e)
            || isa<Expressions::CallExpr>(e)
            || isa<Expressions::SubscriptExpr>(e)
            || isa<Expressions::ParenExpr>(e)
    }

    /// The explicit copy of `e` as source text: `x.copy()`, `(*p).copy()`.
    prot fn _copy_text(self, e: *Expr) -> string {
        var shown = self._spelled(unwrap!(self._tu.strip_parens(e)))
        if self._copy_bare(e) {
            return shown + ".copy()"
        }

        return "(" + shown + ").copy()"
    }

    /// A note `text` at the end of `e` on `b`, with the fix-it (`msg`)
    /// that makes `e` an explicit copy (_copy_text).
    prot fn _copy_fix(self, b: *DiagBuilder, e: *Expr, const text: string, const msg: string) {
        b->note(e->range.end, text)
        if !self._copy_bare(e) {
            b->child_fix(SourceRange(e->range.start, e->range.start), "(", msg)
            b->child_fix(
                SourceRange(e->range.end, e->range.end),
                ").copy()",
                msg,
            )

            return
        }

        b->child_fix(SourceRange(e->range.end, e->range.end), ".copy()", msg)
    }

    /// A copy of place `e` is refused on `b`: when its type copies itself,
    /// the note at its end with the fix-it writing the explicit copy.
    prot fn _offer_copy(self, b: *DiagBuilder, e: *Expr) {
        var *x? = self._tu.strip_parens(e)
        if x == &null
            || x->value_category != Expr::ValueCategory::LValue
            || !self._copies_itself(e) {
            return
        }

        var ts = self._tu.str(self._tu.as_value(e->type_))
        self._copy_fix(
            b,
            e,
            f"'{ts}' has a 'copy' method: write '{self._copy_text(e)}' for an explicit copy",
            "copy it explicitly",
        )
    }

    /// The type of `e` has a public `fn copy(const self) -> Self` that
    /// `.copy()` on it calls (ConformanceChecking::copy_method): in the
    /// record, in its pattern, or in an extension whose bounds the type
    /// meets. A COPY type with no such method also takes `.copy()` (the
    /// Copyable lang item), but that is its copy constructor again, which an
    /// implicit copy already runs: no `.copy()` is offered for it.
    prot fn _copies_itself(self, e: *Expr) -> bool {
        if e->type_ == &null {
            return false
        }

        var *c? = self._tu.as_value(e->type_)
        if c == &null || c->is_dependent() {
            return false
        }

        return ConformanceChecking(self.sc).copy_method(c) != &null
    }
}
