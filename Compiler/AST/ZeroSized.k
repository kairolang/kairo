/// --- The Kairo Project ------------------------------ AST/ZeroSized.k --- ///
///
/// Which types are zero-sized: the one rule Sema's layout, the
/// checks and the emitter all read.
///
///   \detail
///     A zero-sized type occupies no storage (`sizeof T == 0`). The rule,
///     applied to canonical types:
///
///       void                                     yes
///       `[T; 0]`, and `[Z; N]` for a zero-sized Z yes, any N
///       a Kairo struct or class with no vtable    yes when every field is;
///         (no base, no virtual method), not        a record with no fields is
///         imported and not an `ffi` record
///       anything else                            no: a nullable (its flag),
///                                                an enum (its tag), a union,
///                                                a pointer, every other builtin,
///                                                an imported C or C++ type
///
///     An imported empty C++ class is never zero-sized: C++ code takes its
///     size and its address, and clang says 1. An `ffi` record keeps the
///     foreign layout the same way.
///
///     A generic parameter, a generic instance and an array whose extent
///     is a parameter are decided per instance: ZstVerdict::PerInstance.
///     Only Sema can substitute an instance's field types, so
///     EnumLayoutQuery::is_zero_sized answers those, through
///     zst_record_eligible and this function on each substituted field.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_fields,
    decl_generic_params,
    decl_has_ffi_linkage,
    decl_is_imported,
    decl_is_instance,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
}
import Support::NullAddr::is_null_addr

pub enum ZstVerdict derives u8 {
    No,
    Yes,
    /// depends on a generic argument: only an instance answers
    PerInstance,
}

/// The verdict for a record whose fields are `a` and then `b`: no beats
/// per-instance beats yes.
pub fn zst_join(a: ZstVerdict, b: ZstVerdict) -> ZstVerdict {
    if a == ZstVerdict::No || b == ZstVerdict::No {
        return ZstVerdict::No
    }

    if a == ZstVerdict::PerInstance || b == ZstVerdict::PerInstance {
        return ZstVerdict::PerInstance
    }

    return ZstVerdict::Yes
}

/// A method of `methods` is virtual: the record holds a vtable pointer.
pub fn decl_methods_have_vtable(const methods: FrozenList<*Declarations::FunctionDecl>) -> bool {
    for var i: usize = 0; i < methods.size(); ++i {
        var *m = methods[i]
        if !is_null_addr(m)
            && (m->abi == Declarations::AbiKind::Virtual
                || m->abi == Declarations::AbiKind::Override
                || m->body_kind == Declarations::FnBodyKind::Virtual) {
            return true
        }
    }

    return false
}

/// `d` may be zero-sized when its fields are: a Kairo struct or class the
/// user wrote, with no base and no vtable, not imported, not an `ffi`
/// record, not the record of an ADT or a tuple (their layout is the enum's
/// or the tuple's own rule). Its fields decide the rest.
pub fn zst_record_eligible(d: *Decl?) -> bool {
    if d == &null || decl_is_imported(d) || decl_has_ffi_linkage(d) {
        return false
    }

    var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
    if sd != &null {
        return sd->adt_of == &null
            && !sd->is_adt_payload
            && sd->tuple_arity == 0
            && !decl_methods_have_vtable(sd->methods)
    }

    var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
    if cd != &null {
        return cd->derives_list.size() == 0 && !decl_methods_have_vtable(cd->methods)
    }

    return false
}

/// Whether a value of `t` occupies no storage. `depth` stops a record that
/// (invalidly) holds itself by value.
pub fn zst_verdict(t: *Type?, depth: u32 = 0) -> ZstVerdict {
    if t == &null || depth > 64 {
        return ZstVerdict::No
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if c == &null {
        return ZstVerdict::No
    }

    if isa<BuiltinType>(c) {
        return if (cast<BuiltinType>(c)->builtin == BuiltinKind::Void) => (ZstVerdict::Yes)
               else => ZstVerdict::No
    }

    if isa<GenericParamType>(c) {
        return ZstVerdict::PerInstance
    }

    if isa<FixedArrayType>(c) {
        var *fa = cast<FixedArrayType>(c)
        // a runtime array's canonical carries no length (size_bits 0): its
        // storage is the runtime array's own, never a zero-sized form
        if fa->is_incomplete || fa->runtime_extent {
            return ZstVerdict::No
        }

        var ev = zst_verdict(fa->element, depth + 1)
        if ev == ZstVerdict::Yes {
            return ZstVerdict::Yes
        }

        if fa->extent_param != &null {
            return ZstVerdict::PerInstance
        }

        if fa->size_bits == 0 {
            return ZstVerdict::Yes
        }

        return ev
    }

    var *rt? = dyn_cast_if_present<RecordType>(c)
    if rt == &null {
        return ZstVerdict::No
    }

    if !zst_record_eligible(rt->decl) {
        return ZstVerdict::No
    }

    if rt->args.size() > 0
        || decl_is_instance(rt->decl)
        || decl_generic_params(rt->decl).size() > 0
        || c->is_dependent() {
        return ZstVerdict::PerInstance
    }

    var fs = decl_fields(rt->decl)
    var v  = ZstVerdict::Yes
    for var i: usize = 0; i < fs.size(); ++i {
        var *f = fs[i]
        if is_null_addr(f) || f->is_static() {
            continue
        }

        v = zst_join(v, zst_verdict(f->type_, depth + 1))
        if v == ZstVerdict::No {
            return v
        }
    }

    return v
}

/// zst_verdict(t) is Yes: zero-sized whatever instance it is in.
pub fn is_zero_sized(t: *Type?) -> bool {
    return zst_verdict(t) == ZstVerdict::Yes
}
