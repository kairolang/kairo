/// --- The Kairo Project -------------------- Sema/Check/FinalExtension.k --- ///
///
/// A `final extend` closes its target, and a `final class` closes itself:
/// any other `extend` block of that target is an error (SC393E).
///
///   \detail
///     A file reports every pair it sees: a final block and another block
///     of a target it closes, both visible here, whichever files hold
///     them. "Sees" is the extension-visibility rule member lookup already
///     applies (extension_visible): the block's own file, a file it
///     imports or one those re-export, the builtin files, and the file
///     that declares the extended record. So a final block written beside
///     its type closes the type everywhere the type is visible, one in a
///     library closes it for every file importing that library, and a file
///     importing two sibling modules, one final and one not, is an error
///     though neither module sees the other. A file's verdict depends only
///     on what it sees, never on which other files the build holds or on
///     check order: everything a file sees is resolved before it is
///     checked. A pair several files see is one diagnostic (the engine
///     drops a repeat).
///
///     The error is at the other block, with a note at the final one,
///     against the first final block in file order that closes it. Two
///     final blocks of one target that see each other are both errors.
///     An extend of a `final class` (or an instance of one) is an error
///     wherever it is, with a note at the class; a class imported from C++
///     is not closed by its `final`.
///
///     Which targets a final block closes:
///
///       final extend Box<i32>            Box<i32> exactly
///       final extend <T> Box<T>          every block whose target the
///                                        pattern matches: Box<i64>, and
///                                        `extend <U> Box<U>` itself
///       final extend <T> Box<*T>         Box<*i32>, not Box<i32> and not
///                                        `extend <U> Box<U>`
///
///     A non-generic final block never closes a generic one: `final extend
///     Box<i32>` beside `extend <T> Box<T>` is no error.
///
///   Phase: CHECKS, before ExprTyper. Reads only T's canonical targets.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import AST::DeclFacts::{
    decl_generic_params,
    decl_instantiated_from,
    decl_is_imported,
    decl_is_instance,
}
import AST::Node::Base::Type
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    ExtensionDecl,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::SemaContext::SemaContext
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::TypeUtil::TypeUtil

pub class FinalExtensionCheck {
    pub var  sc:  *SemaContext
    priv var _ml: MemberLookup
    priv var _tu: TypeUtil

    fn FinalExtensionCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._ml = MemberLookup(sc)
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        if self.sc->tu == &null {
            return
        }

        var seen:   [*ExtensionDecl]
        var finals: [*ExtensionDecl]
        self._ml.seen_extensions(&seen)
        for var i: usize = 0; i < seen.size(); ++i {
            if seen[i]->is_final {
                finals.push(seen[i])
            }
        }

        for var i: usize = 0; i < seen.size(); ++i {
            self._check(seen[i], &finals)
        }
    }

    /// Reports `x` when its target is a `final class`, else against the
    /// first of `finals` that closes it.
    priv fn _check(self, x: *ExtensionDecl, finals: *[*ExtensionDecl]) {
        var *c?  = canon_unqual(unwrap!(x->target)->canonical)
        var *fc? = _final_class_of(c)
        if fc != &null && self._judged(x) {
            var ty = self._tu.str(c)
            var b = self.sc->diag->report(
                DiagID::SC393E,
                x->range.start,
                f"'{ty}' cannot be extended: it is a 'final' class",
            )

            b.first(unwrap!(x->target)->range)
            b.note(
                DiagCode(DiagID::SC393N),
                unwrap!(fc)->range.start,
                f"'final' here closes '{self._tu.decl_name(unwrap!(fc))}' to 'extend'",
            )->child_first(unwrap!(fc)->name.range)
            b.emit()
            return
        }

        for var i: usize = 0; i < finals->size(); ++i {
            var *f = (*finals)[i]
            if f == x || !self._closes(f, c) {
                continue
            }

            if !self._judged(x) {
                return
            }

            var ty = self._tu.str(c)
            var b = self.sc->diag->report(
                DiagID::SC393E,
                x->range.start,
                f"'{ty}' cannot be extended here: a 'final extend' closes it",
            )

            b.first(unwrap!(x->target)->range)
            b.note(
                DiagCode(DiagID::SC393N),
                f->range.start,
                f"this 'final extend' closes '{ty}'",
            )->child_first(unwrap!(f->target)->range)
            b.emit()
            return
        }
    }

    /// `x` is judged here: any block but the builtin library's, which no
    /// user's `final` closes (`final extend <T> [T]` leaves the library's
    /// own `extend <T> [T]` blocks alone). A builtin file's own TU judges
    /// its blocks as any file does.
    priv fn _judged(self, x: *ExtensionDecl) -> bool {
        var fid = self._tu.fid_of(x)
        return fid == self.sc->ctx->fid || self.sc->g == &null || !self.sc->g->is_builtin_fid(fid)
    }

    /// Final block `f` closes target `c`: the same type when `f` is not
    /// generic, else a target `f`'s pattern matches (a dependent `c` as
    /// written, so `extend <U> Box<U>` meets `<T> Box<T>` and not
    /// `<T> Box<*T>`).
    priv fn _closes(self, f: *ExtensionDecl, c: *Type?) -> bool {
        if f->target == &null || unwrap!(f->target)->canonical == &null || c == &null {
            return false
        }

        if decl_generic_params(f).size() == 0 {
            return canon_unqual(unwrap!(f->target)->canonical) == c
        }

        var d = Deduction(self.sc, &null)
        return d.bind_extension_target(f, c)
    }
}

/// The `final class` `c` is, or an instance of, or null. A class imported
/// from C++ is not one: its `final` is about C++ derivation, and `extend`
/// on it adds Kairo members only.
priv fn _final_class_of(c: *Type?) -> *ClassDecl? {
    if !isa_and_present<RecordType>(c) {
        return &null
    }

    var *d? = cast<RecordType>(unwrap!(c))->decl
    if d != &null && decl_is_instance(d) && decl_instantiated_from(d) != &null {
        d = decl_instantiated_from(d)
    }

    var *cd? = dyn_cast_if_present<ClassDecl>(d)
    if cd == &null || !unwrap!(cd)->is_final || decl_is_imported(cd) {
        return &null
    }

    return cd
}
