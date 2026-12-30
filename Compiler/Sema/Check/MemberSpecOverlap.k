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
///     the method's, unless a third fixes exactly that combination. Arguments
///     that are one type to the backend (TypeUtil::cxx_same: `usize` and
///     `u64` on x86_64 Linux) are the same, and R052E: one body would run for both.
///     So are they where one fixes less than the other: only equal arguments
///     make the one that fixes both the more specialized.
///
///     The specializations of a method sit in any file that imports its
///     class, and those files need not import each other, so no one file's
///     Sema sees them all. The driver asks once every file that can write one
///     is typed (FrontendAction::check_spec_overlaps).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::GlobalDisambigTable::GlobalDisambigTable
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
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil

/// `spec` and `other` overlap; the error is reported at `spec`.
pub struct SpecOverlap {
    pub var spec:  *FunctionDecl
    pub var other: *FunctionDecl
    /// They fix two Kairo types that are one type for the target
    pub var twin: bool
}

/// Orders reports by where they are printed, then by the note's place.
pub fn overlap_place(o: *const SpecOverlap) -> u64 {
    return ((o->spec->range.start.raw() as u64) << 32) | (o->other->range.start.raw() as u64)
}

pub fn report_overlap(o: *const SpecOverlap, sink: *BufferedDiagSink) {
    var nm = decl_name(o->spec)
    var b = sink->report(
        if o->twin => DiagID::R052E else => DiagID::SC333E,
        o->spec->range.start,
        if o->twin => f"two specializations of '{nm}' have arguments that are one type for this target, so one body would run for both: remove one of them"
        else => f"two specializations of '{nm}' both apply to one instance and argument list, and neither fixes both: specialize that combination itself, with `fn <> {nm}<...>` in an extension of the instance",
    )

    b.first(o->spec->range)
    b.note(
        DiagCode(if o->twin => DiagID::R052N else => DiagID::SC333N),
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
/// Canonical types are interned, so they compare by address; with `tu`, two
/// that are one type for the target are the same too
priv fn _same_method_args(a: *FunctionDecl, b: *FunctionDecl, tu: *TypeUtil? = null) -> bool {
    if a->spec_kind != b->spec_kind || a->spec_args.size() != b->spec_args.size() {
        return false
    }

    for var i: usize = 0; i < a->spec_args.size(); ++i {
        var *ca? = a->spec_args[i]->canonical
        var *cb? = b->spec_args[i]->canonical
        if ca != cb && (tu == &null || !tu->cxx_same(ca, cb, true)) {
            return false
        }
    }

    return true
}

/// One of `specs` is written for `inst` and for the method arguments of
/// `args`: it takes that combination from any wider one
priv fn _is_written(const specs: *[*Decl], inst: *RecordType?, args: *FunctionDecl) -> bool {
    for var i: usize = 0; i < specs->size(); ++i {
        var *c = cast<FunctionDecl>((*specs)[i])
        if _fixed_instance(c) == inst && _same_method_args(c, args) {
            return true
        }
    }

    return false
}

/// `a`, which fixes the instance or the method's arguments, is wider than
/// `b`, which fixes both, and what `a` fixes is another Kairo type than
/// `b`'s and one type with it for the target: `b`'s body would run where
/// `a`'s is chosen. With equal types `b` is the more specialized one
priv fn _wider_twin(a: *FunctionDecl, b: *FunctionDecl, specs: *[*Decl], tu: *TypeUtil) -> bool {
    var *ai? = _fixed_instance(a)
    var *bi? = _fixed_instance(b)
    if bi == &null || b->spec_kind != SpecKind::Explicit {
        return false
    }

    if ai == &null {
        return a->spec_kind == SpecKind::Explicit
            && !_same_method_args(a, b)
            && _same_method_args(a, b, tu)
            && !_is_written(specs, bi, a)
    }

    return a->spec_kind != SpecKind::Explicit
        && ai != bi
        && tu->cxx_same(ai, bi, true)
        && !_is_written(specs, ai, b)
}

/// Every overlap among the specializations of class method `m`, appended to
/// `out`. A poisoned one, reported before, is not reported again, and the
/// combination it writes still counts as written
pub fn member_spec_overlaps(m: *Decl, g: *GlobalDisambigTable, out: *[SpecOverlap]) {
    var specs: [*Decl]
    Speller::member_specs_of(m, &specs, g->instances(), true)
    if specs.size() < 2 {
        return
    }

    // which types are one is the target's answer, the same in every file
    var *ctx? = g->get_context(Speller::fid_of(m))
    if ctx == &null {
        return
    }

    var sc = SemaContext(unwrap!(ctx), g)
    var tu = TypeUtil(&sc)
    for var i: usize = 0; i < specs.size(); ++i {
        if specs[i]->is_poisoned() {
            continue
        }

        var *a   = cast<FunctionDecl>(specs[i])
        var *ai? = _fixed_instance(a)
        for var j: usize = 0; j < specs.size(); ++j {
            if i == j || specs[j]->is_poisoned() {
                continue
            }

            var *b   = cast<FunctionDecl>(specs[j])
            var *bi? = _fixed_instance(b)
            var same = j > i && ai == bi && _same_method_args(a, b)
            var twin = (j > i
                && !same
                && (ai == bi || tu.cxx_same(ai, bi, true))
                && _same_method_args(a, b, &tu))
                || _wider_twin(a, b, &specs, &tu)
            var cross = ai == &null
                && a->spec_kind == SpecKind::Explicit
                && bi != &null
                && b->spec_kind != SpecKind::Explicit
                && !_is_written(&specs, bi, a)
            if same || twin || cross {
                out->push(SpecOverlap { spec: b, other: a, twin: twin })
            }
        }
    }
}
