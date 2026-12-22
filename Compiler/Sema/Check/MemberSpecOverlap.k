/// --- The Kairo Project --------------- Sema/Check/MemberSpecOverlap.k --- ///
///
/// Two specializations of one class method that both apply to an instance
/// and argument list where neither is more specialized (SC333E,
/// Compiler/Spec/Generics.md#member-specializations).
///
///   \detail
///     A member specialization fixes the class's arguments (`extend G<u8>`),
///     the method's (`fn <> m<i32>`) or both. Two overlap when they fix the
///     same arguments, or when one fixes only the class's and the other only
///     the method's, unless a third fixes exactly that combination.
///
///     The specializations of a method sit in any file that imports its
///     class, and those files need not import each other, so no one file's
///     Sema sees them all. The driver asks once every file that can write one
///     is typed (FrontendAction::_check_spec_overlaps).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
    decl_name,
}
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    SpecKind,
}
import Codegen::Spell::Spell::Speller
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID

/// `spec` and `other` overlap; the error is reported at `spec`.
pub struct SpecOverlap {
    pub var spec:  *FunctionDecl
    pub var other: *FunctionDecl
}

/// Orders reports by where they are printed, then by the note's place.
pub fn overlap_place(o: *const SpecOverlap) -> u64 {
    return ((o->spec->range.start.raw() as u64) << 32) | (o->other->range.start.raw() as u64)
}

pub fn report_overlap(o: *const SpecOverlap, sink: *BufferedDiagSink) {
    var nm = decl_name(o->spec)
    var b = sink->report(
        DiagID::SC333E,
        o->spec->range.start,
        f"two specializations of '{nm}' both apply to one instance and argument list, and neither fixes both: specialize that combination itself, with `fn <> {nm}<...>` in an extension of the instance",
    )

    b.first(o->spec->range)
    b.note(
        DiagCode(DiagID::SC333N),
        o->other->range.start,
        "the other specialization is here",
    )->child_first(o->other->range)
    b.emit()
}

/// The instance member specialization `s` is written for, or null when it
/// holds for every one (`extend <T> G<T>`, or a class that is not generic).
priv fn _fixed_instance(s: *FunctionDecl) -> *RecordType? {
    var *ext? = decl_extension_of(s)
    if ext == &null || ext->target == &null || decl_generic_params(ext).size() > 0 {
        return &null
    }

    var *rt? = dyn_cast_if_present<RecordType>(
        canon_unqual(unwrap!(ext->target)->canonical),
    )

    if rt == &null || rt->args.size() == 0 {
        return &null
    }

    return rt
}

/// `a` and `b` fix the same arguments of the method, or neither fixes any.
/// Canonical types are interned, so they compare by address.
priv fn _same_method_args(a: *FunctionDecl, b: *FunctionDecl) -> bool {
    if a->spec_kind != b->spec_kind || a->spec_args.size() != b->spec_args.size() {
        return false
    }

    for var i: usize = 0; i < a->spec_args.size(); ++i {
        if a->spec_args[i]->canonical != b->spec_args[i]->canonical {
            return false
        }
    }

    return true
}

/// Every overlap among the specializations of class method `m`, appended to
/// `out`. A poisoned one, reported before, takes no part.
pub fn member_spec_overlaps(m: *Decl, reg: *InstantiationRegistry, out: *[SpecOverlap]) {
    var specs: [*Decl]
    Speller::member_specs_of(m, &specs, reg)
    for var i: usize = 0; i < specs.size(); ++i {
        var *a   = cast<FunctionDecl>(specs[i])
        var *ai? = _fixed_instance(a)
        for var j: usize = 0; j < specs.size(); ++j {
            if i == j {
                continue
            }

            var *b   = cast<FunctionDecl>(specs[j])
            var *bi? = _fixed_instance(b)
            var hit  = j > i && ai == bi && _same_method_args(a, b)
            if !hit
                && ai == &null
                && a->spec_kind == SpecKind::Explicit
                && bi != &null
                && b->spec_kind != SpecKind::Explicit {
                hit = true
                for var k: usize = 0; hit && k < specs.size(); ++k {
                    var *c = cast<FunctionDecl>(specs[k])
                    hit = !(_fixed_instance(c) == bi && _same_method_args(c, a))
                }
            }

            if hit {
                out->push(SpecOverlap { spec: b, other: a })
            }
        }
    }
}
