/// --- The Kairo Project ------------- Sema/Foreign/MacroConst/Report.k --- ///
///
/// A C macro use's diagnostics, emitted where its literal is first read:
/// expression typing, or ConstEval (an array length, a generic value
/// argument, an `eval if` condition). The resolve stage worked them out;
/// this emits them, once per written use however many literals it became.
///
///   \detail
///     They wait for a read because the resolve stage runs before `eval if`
///     folding (a condition reads the value), and a use in a branch the fold
///     discards must say nothing, as an unknown Kairo macro there says
///     nothing. Nothing reads a discarded literal, so it never reports.
///
///     A failed use's literal has no value and no type. Every reader stops
///     quietly after report_foreign_use says so (the typer poisons the
///     literal): the error above is the one error for the mistake.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::TranslationUnit::{
    ForeignMacroState,
    ForeignMacroUse,
}
import AST::Node::PrimaryExpressions::IntegerLiteralExpr
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Sema::SemaContext::SemaContext
import Support::NullAddr::is_null_addr

/// The entry C macro literal `lit` stands for; null for any other literal.
/// Read through the literal's own context: a generic body is typed again
/// for each instance, under another file's Sema, and the entry is the
/// file's that wrote it.
pub fn foreign_use_of(lit: *IntegerLiteralExpr) -> *ForeignMacroUse? {
    if lit->foreign == u32::MAX || is_null_addr(lit->ctx) || lit->ctx->tu == &null {
        return null
    }

    var *uses = &unwrap!(lit->ctx->tu)->foreign_macro_uses
    if (lit->foreign as usize) >= uses->size() {
        return null
    }

    return uses->get(lit->foreign as usize)
}

/// Emits `lit`'s diagnostics the first time any reader meets one of the
/// use's literals. True when the literal holds its value; false for a use
/// that failed (its error is out), and the caller adds no error of its own.
/// Any literal with no C macro behind it is true.
pub fn report_foreign_use(sc: *SemaContext, lit: *IntegerLiteralExpr) -> bool {
    if lit->foreign == u32::MAX {
        return true
    }

    var *u? = foreign_use_of(lit)
    if u == &null {
        return false
    }

    var *e = unwrap!(u)
    report_use(sc, e)
    return e->state == ForeignMacroState::Resolved && lit->is_pinned()
}

/// `e`'s diagnostics, once. Through a trial's suppression too (an overload
/// tried and dropped): the verdict holds for every read, and the failed
/// literal is poisoned at this one, so no later read would report it.
pub fn report_use(sc: *SemaContext, e: *ForeignMacroUse) {
    if e->reported {
        return
    }

    e->reported = true
    var held = sc->diag->lift_suppress()
    for var i: usize = 0; i < e->diags.size(); ++i {
        _emit(sc, e, i)
    }

    sc->diag->restore_suppress(held)
}

/// The note code of a macro diagnostic's own code.
priv fn _note_code(code: DiagID) -> DiagCode {
    if code == DiagID::R095E {
        return DiagCode(DiagID::R095N)
    }

    if code == DiagID::R097W {
        return DiagCode(DiagID::R097N)
    }

    return DiagCode(DiagID::R096N)
}

priv fn _emit(sc: *SemaContext, e: *ForeignMacroUse, i: usize) {
    var *d = &e->diags[i]
    var nc = _note_code(d->code as DiagID)
    var b = sc->diag->report(
        d->code as DiagID,
        e->site.start,
        d->message.copy(),
    )

    b.first(e->site)
    // inside a Kairo macro's expansion: the use as the file wrote it
    if e->site.start.id != e->written.start.id {
        b.note(e->written.start, "expanded from here")->child_first(e->written)
    }

    for var k: usize = 0; k < d->notes.size(); ++k {
        var *n = &d->notes[k]
        if n->at.is_valid() {
            b.note(nc, n->at.start, n->text.copy())->child_first(n->at)
        } else {
            b.note(nc, n->text.copy())
        }
    }

    b.emit()
}
