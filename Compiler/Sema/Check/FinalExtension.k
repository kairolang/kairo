/// --- The Kairo Project -------------------- Sema/Check/FinalExtension.k --- ///
///
/// A `final extend` closes its target: every other `extend` block of that
/// target is an error in a file that sees the final block (SC393E).
///
///   \detail
///     "Sees" is the extension-visibility rule member lookup already
///     applies (extension_visible): the block's own file, a file it
///     imports or one those re-export, the builtin files, and the file
///     that declares the extended record. So a final block written beside
///     its type closes the type everywhere the type is visible, and a
///     final block in a library closes it for every file importing that
///     library. A file that does not see the final block is not judged by
///     it, so a file's verdict does not depend on which other files the
///     build happens to hold, and never on check order: everything a file
///     sees is resolved before the file is checked.
///
///     The error is at the other block, with a note at the final one. Each
///     block is reported once, from its own file, against the first final
///     block that closes it. Two final blocks of one target that see each
///     other are both errors.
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

import AST::DeclFacts::decl_generic_params
import AST::Node::Base::Type
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    isa_and_present,
}
import AST::Node::Declarations::ExtensionDecl
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Sema::Resolve::MemberLookup::{
    MemberLookup,
    extension_gate_holds,
    resolved_extensions_in,
}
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

        var own: [*ExtensionDecl]
        resolved_extensions_in(self.sc->tu, &own)
        for var i: usize = 0; i < own.size(); ++i {
            // a conditional block whose gate fails does not exist in this TU
            if extension_gate_holds(self.sc, own[i]) {
                self._check(own[i])
            }
        }
    }

    /// Reports `x` against the first final block it sees that closes it.
    priv fn _check(self, x: *ExtensionDecl) {
        var *c?                    = canon_unqual(unwrap!(x->target)->canonical)
        var near: [*ExtensionDecl]
        if isa_and_present<RecordType>(c) {
            self._ml.extensions_of_record(cast<RecordType>(unwrap!(c))->decl, &near)
        } else {
            var unsafe *exts = self._ml.extensions_of_type(c)
            if exts != &null {
                for var i: usize = 0; i < exts->size(); ++i {
                    near.push((*exts)[i])
                }
            }
        }

        for var i: usize = 0; i < near.size(); ++i {
            var *f = near[i]
            if f == x || !f->is_final || !self._closes(f, c) {
                continue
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
