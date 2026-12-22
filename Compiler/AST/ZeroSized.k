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
///       a non-generic Kairo union                 yes when every member is;
///                                                an empty one is
///       a non-generic ADT with exactly one        yes (adt_zero_sized): one
///         variant, its payload all zero-sized     tag value carries nothing
///       a closed plain enum with one variant,     yes (plain_enum_zero_sized):
///         no `derives`, at namespace scope         its one value is a constant
///       anything else                            no: a nullable (its flag),
///                                                any other enum (its tag),
///                                                a pointer, every other builtin,
///                                                an imported C or C++ type
///
///     An imported empty C++ class is never zero-sized: C++ code takes its
///     size and its address, and clang says 1. An `ffi` record keeps the
///     foreign layout the same way.
///
///     A generic parameter, an array whose extent is a parameter, and a
///     generic instance whose pattern has a field typed by a parameter are
///     decided per instance: ZstVerdict::PerInstance. An instance whose
///     pattern's fields decide it whatever the arguments takes that answer.
///     Only Sema can substitute an instance's field types, so
///     EnumLayoutQuery::is_zero_sized answers the rest, through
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

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::DeclContextKind
import AST::DeclFacts::{
    decl_fields,
    decl_generic_params,
    decl_has_ffi_linkage,
    decl_has_partials,
    decl_is_imported,
    decl_is_instance,
    decl_pattern,
    decl_spec_kind,
    peel_ref,
    representative,
    variant_stored_payload,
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
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    PointerType,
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

/// `d` is a struct or class the user wrote in Kairo: not imported, not an
/// `ffi` record, not the record of an ADT or a tuple (their layout is the
/// enum's or the tuple's own rule). Its fields are laid out by Kairo's
/// rule, so one a generic argument decides may be a `__kairo_m`.
pub fn zst_kairo_record(d: *Decl?) -> bool {
    if d == &null || decl_is_imported(d) || decl_has_ffi_linkage(d) {
        return false
    }

    var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
    if sd != &null {
        return sd->adt_of == &null && !sd->is_adt_payload && sd->tuple_arity == 0
    }

    return isa_and_present<Declarations::ClassDecl>(d)
}

/// `d` may be zero-sized when its fields are: a zst_kairo_record with no
/// base and no vtable, or a non-generic named union (a memberless union in
/// C++, zst_union_member). Its fields decide the rest.
pub fn zst_record_eligible(d: *Decl?) -> bool {
    var *ud? = dyn_cast_if_present<Declarations::UnionDecl>(d)
    if ud != &null {
        return !decl_is_imported(d)
            && !decl_has_ffi_linkage(d)
            && !ud->is_anonymous
            && decl_generic_params(d).size() == 0
            && !decl_is_instance(d)
    }

    if !zst_kairo_record(d) {
        return false
    }

    var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
    if sd != &null {
        return !decl_methods_have_vtable(sd->methods)
    }

    var *cd = cast<Declarations::ClassDecl>(unwrap!(d))
    return cd->derives_list.size() == 0 && !decl_methods_have_vtable(cd->methods)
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

        // an extent only an instance knows may be 0; one an eval expression
        // computes outside any generic is not modelled, so it is not
        if fa->extent_param != &null {
            return if (c->is_dependent()
                       || c->is_instantiation_dependent()) => (ZstVerdict::PerInstance)
                   else => ZstVerdict::No
        }

        return if (fa->size_bits == 0) => (ZstVerdict::Yes) else => ev
    }

    var *rt? = dyn_cast_if_present<RecordType>(c)
    if rt == &null {
        return ZstVerdict::No
    }

    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(rt->decl)
    if en != &null {
        return if (adt_zero_sized(en) || plain_enum_zero_sized(en)) => (ZstVerdict::Yes)
               else => ZstVerdict::No
    }

    if !zst_record_eligible(rt->decl) {
        return ZstVerdict::No
    }

    // an explicit spec's fields are its own, written for its arguments
    if decl_spec_kind(rt->decl) == Declarations::SpecKind::Explicit {
        return zst_fields_verdict(
            rt->decl,
            depth,
            create_empty_frozen_list<*Type>(),
        )
    }

    // an instance's fields are its pattern's at its arguments, unless a
    // partial spec was selected for it, which only Sema knows
    // (TypeUtil::instance_body): a template with one is decided per instance
    if decl_has_partials(representative(decl_pattern(rt->decl))) {
        return ZstVerdict::PerInstance
    }

    // an instance lists no base and no method of its own, so its pattern says
    // whether it holds a vtable pointer or a base
    if !zst_record_eligible(representative(decl_pattern(rt->decl))) {
        return ZstVerdict::No
    }

    // a field typed by one of the pattern's own parameters reads its argument
    if rt->args.size() > 0
        || decl_is_instance(rt->decl)
        || decl_generic_params(rt->decl).size() > 0
        || c->is_dependent() {
        return zst_fields_verdict(
            representative(decl_pattern(rt->decl)),
            depth,
            rt->args,
        )
    }

    return zst_fields_verdict(rt->decl, depth, rt->args)
}

/// The verdict for the record `d` itself, its fields read as declared: no
/// when it is not zst_record_eligible, per-instance when a field's type
/// names a parameter. The emitter gives a record whose verdict is not no
/// its zero-sized marker (LowerTargets::zst_mark).
pub fn zst_decl_verdict(d: *Decl?) -> ZstVerdict {
    if !zst_record_eligible(d) {
        return ZstVerdict::No
    }

    return zst_fields_verdict(d, 0, create_empty_frozen_list<*Type>())
}

/// The verdicts of `d`'s per-object fields joined, a field typed by a
/// non-pack parameter of `d` read as its argument in `args` (none: as
/// declared).
fn zst_fields_verdict(d: *Decl?, depth: u32, const args: FrozenList<*Type>) -> ZstVerdict {
    var fs = decl_fields(d)
    var v  = ZstVerdict::Yes
    for var i: usize = 0; i < fs.size(); ++i {
        var *f = fs[i]
        if is_null_addr(f) || f->is_static() {
            continue
        }

        var *ft? = f->type_
        var *gp? = dyn_cast_if_present<GenericParamType>(
            canon_unqual(
                if (ft != &null && ft->canonical != &null) => (ft->canonical) else => ft,
            ),
        )

        // a partial specialization's parameters are not the arguments' order
        if gp != &null
            && !gp->is_pack
            && decl_spec_kind(d) != Declarations::SpecKind::Partial
            && (gp->param_index as usize) < args.size()
            && representative(gp->owner) == representative(d) {
            ft = args[gp->param_index as usize]
        }

        v = zst_join(v, zst_verdict(ft, depth + 1))
        if v == ZstVerdict::No {
            return v
        }
    }

    return v
}

/// A field declared with type `t` is stored as the member wrapper
/// (LowerTargets::zst_field) and read through `.get()`: `t` is a zero-sized
/// record in every instance. Every other field is stored as its type is, so
/// a zero-sized type there takes what C++ gives it: an empty class one
/// byte. Sema's layout and the emitter both ask this.
pub fn zst_field_wrapped(t: *Type?) -> bool {
    return t != &null && zst_verdict(t) == ZstVerdict::Yes && zst_class_form(t)
}

/// `t` is a class in C++ wherever it may be zero-sized: a record, or an
/// array the emitter spells `__kairo_za<E, N, ..>` (zst_array_form), the
/// `__kairo_zarray<E, N>` class where E is zero-sized or N is 0. `void` is
/// the unit class there (Speller::value_decl): C++'s `void` is no member type.
pub fn zst_class_form(t: *Type?) -> bool {
    var *c? = canon_unqual(
        if (t != &null && t->canonical != &null) => (t->canonical) else => t,
    )

    var *b? = dyn_cast_if_present<BuiltinType>(c)
    if b != &null {
        return unwrap!(b)->builtin == BuiltinKind::Void
    }

    return isa_and_present<RecordType>(c) || zst_array_form(c)
}

/// `t` is a complete fixed array that may be zero-sized: `[T; 0]`, or one
/// whose element may be zero-sized. The emitter spells it
/// `__kairo_za<E, N, raw>`, which is `__kairo_zarray<E, N>` (one address,
/// N constructions, aligned like E) where E is zero-sized or N is 0, and
/// `raw` everywhere else; a known one is the zarray itself.
pub fn zst_array_form(t: *Type?) -> bool {
    var *c? = canon_unqual(
        if (t != &null && t->canonical != &null) => (t->canonical) else => t,
    )

    var *fa? = dyn_cast_if_present<FixedArrayType>(c)
    if fa == &null || fa->is_incomplete || fa->runtime_extent {
        return false
    }

    return (fa->size_bits == 0 && fa->extent_param == &null)
        || zst_verdict(fa->element) != ZstVerdict::No
}

/// How a field is stored (zst_field_form).
pub enum ZstFieldForm derives u8 {
    /// as its type is: a zero-sized type there is what C++ gives it
    Plain,
    /// `__kairo_zf<Z, I>`, read through `.get()`: zero-sized in every instance
    Wrapped,
    /// `__kairo_m<T, I>`, read through `::__kairo_mv(..)`: T itself, or the
    /// wrapper in an instance where T is zero-sized
    Member,
}

/// How the field `d` is stored. Wrapped: a per-object field of a zero-sized
/// type in class form (zst_field_wrapped), or an ADT payload store
/// (adt_store_member). Member: a per-object field of a zst_kairo_record, its
/// type a generic parameter or a class form decided per instance; a pack
/// element never is.
/// Sema's layout and the emitter both ask this, so their sizes agree.
pub fn zst_field_form(d: *Decl?) -> ZstFieldForm {
    var *f? = dyn_cast_if_present<Declarations::FieldDecl>(d)
    if f == &null || f->is_static() || f->is_eval() || f->type_ == &null {
        return ZstFieldForm::Plain
    }

    if zst_field_wrapped(f->type_) || adt_store_member(f) {
        return ZstFieldForm::Wrapped
    }

    var *t = unwrap!(f->type_)
    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if zst_verdict(t) != ZstVerdict::PerInstance || f->semantic_dc == &null {
        return ZstFieldForm::Plain
    }

    var *gp? = dyn_cast_if_present<GenericParamType>(c)
    if (gp == &null || gp->is_pack) && !zst_class_form(c) {
        return ZstFieldForm::Plain
    }

    return if (zst_kairo_record(unwrap!(f->semantic_dc)->owner_decl())) => (ZstFieldForm::Member)
           else => ZstFieldForm::Plain
}

/// For a pointer `t` (a reference to one included), whether its pointee is
/// zero-sized, so a step over it moves by 0; a `void` pointee keeps C++'s
/// byte step, so it never is. No for anything else.
pub fn zst_pointee_verdict(t: *Type?) -> ZstVerdict {
    if t == &null || t->canonical == &null {
        return ZstVerdict::No
    }

    var *c? = canon_unqual(t->canonical)
    var *r? = peel_ref(c)
    if r != c && r != &null {
        c = canon_unqual(unwrap!(r)->canonical)
    }

    var *p? = dyn_cast_if_present<PointerType>(c)
    if p == &null {
        return ZstVerdict::No
    }

    var *pe? = canon_unqual(p->pointee)
    if isa_and_present<BuiltinType>(pe) && cast<BuiltinType>(unwrap!(pe))->builtin == BuiltinKind::Void {
        return ZstVerdict::No
    }

    return zst_verdict(p->pointee)
}

/// `alignof t` is asked of the instance (AlignOfExpr::instance_sized) where
/// `t` may be zero-sized: `void` has no backend alignment.
pub fn zst_align_queried(t: *Type?) -> bool {
    return zst_verdict(t) != ZstVerdict::No
}

/// zst_verdict(t) is Yes: zero-sized whatever instance it is in.
pub fn is_zero_sized(t: *Type?) -> bool {
    return zst_verdict(t) == ZstVerdict::Yes
}

/// `en` is a non-generic ADT with a payload, every payload field of which
/// is zero-sized in class form (so stored wrapped): its payloads take no
/// byte and there is no union. Each payload struct sits in its own
/// `__kairo_zs<P, I>`, an empty class that never builds what it holds:
/// the variant constructor builds the live one in place, as a union
/// member would be. Such an enum is its tag; adt_zero_sized drops that too.
pub fn adt_payloads_zero_sized(en: *Declarations::EnumDecl?) -> bool {
    if en == &null || !en->is_adt || decl_is_imported(en) || decl_has_ffi_linkage(en) {
        return false
    }

    if decl_generic_params(en).size() > 0 || decl_is_instance(en) {
        return false
    }

    var any = false
    for var i: usize = 0; i < en->variants.size(); ++i {
        var *v = en->variants[i]
        if is_null_addr(v) {
            continue
        }

        if v->is_pack_expansion {
            return false
        }

        var ps = variant_stored_payload(v)
        for var j: usize = 0; j < ps.size(); ++j {
            var *f = ps[j]
            if is_null_addr(f) || !zst_field_wrapped(f->type_) {
                return false
            }

            any = true
        }
    }

    return any
}

/// `en` is zero-sized (ZST-2 B): adt_payloads_zero_sized with exactly one
/// variant, so its one tag value carries nothing. The tag is stored as
/// `__kairo_ztag`, an empty class, and reads as the constant 0. A one-variant
/// enum with no payload is plain_enum_zero_sized's.
pub fn adt_zero_sized(en: *Declarations::EnumDecl?) -> bool {
    return en != &null && en->variants.size() == 1 && adt_payloads_zero_sized(en)
}

/// `en` is a plain enum stored in no byte: closed, no `derives`, exactly one
/// variant, so its one value is a constant and `as` reads that. An `@open`
/// one may hold any value of its word, a `derives` one asked for its word,
/// an imported or `ffi` one is C's. The backend's form is an empty class
/// with the variant as a static member, which only namespace scope can
/// define out of line: a nested or local one keeps its byte.
pub fn plain_enum_zero_sized(en: *Declarations::EnumDecl?) -> bool {
    if en == &null {
        return false
    }

    // a forward declaration has no variants: its definition decides
    var unsafe *def = en->definition()
    var d: *Declarations::EnumDecl = if (def != &null) => (unsafe (def as *Declarations::EnumDecl))
                                     else => unwrap!(en)
    if d->is_adt || d->is_open || d->underlying != &null || d->variants.size() != 1 {
        return false
    }

    if decl_is_imported(d) || decl_has_ffi_linkage(d) || is_null_addr(d->variants[0]) {
        return false
    }

    var *dc? = d->semantic_dc
    return dc != &null
        && (dc->dc_kind == DeclContextKind::TranslationUnit
            || dc->dc_kind == DeclContextKind::Module)
}

/// `f` is the member of an adt_payloads_zero_sized enum that holds one
/// variant's payload struct: `__kairo_zs<P, I>`, read through `.get()`.
pub fn adt_store_member(f: *Declarations::FieldDecl?) -> bool {
    if f == &null || f->semantic_dc == &null || f->type_ == &null {
        return false
    }

    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
        unwrap!(f->semantic_dc)->owner_decl(),
    )

    if en == &null || !adt_payloads_zero_sized(en) {
        return false
    }

    var *t = unwrap!(f->type_)
    var *rt? = dyn_cast_if_present<RecordType>(
        canon_unqual(if (t->canonical != &null) => (t->canonical) else => t),
    )

    var *ps? = if (rt != &null) => (dyn_cast_if_present<Declarations::StructDecl>(
                   rt->decl,
               ))
               else => &null
    return ps != &null && ps->is_adt_payload
}

/// `d` is a member of a zero-sized union, which C++ sees as a memberless
/// union: the member is an accessor returning the value at the union's
/// address, so a use spells `u.a()`.
pub fn zst_union_member(d: *Decl?) -> bool {
    var *f? = dyn_cast_if_present<Declarations::FieldDecl>(d)
    if f == &null || f->is_static() || f->semantic_dc == &null {
        return false
    }

    var *o? = unwrap!(f->semantic_dc)->owner_decl()
    return isa_and_present<Declarations::UnionDecl>(o) && zst_decl_verdict(o) == ZstVerdict::Yes
}

/// `d` is marked zero-sized for the backend (LowerTargets::zst_mark): a
/// record whose verdict is not no, a tagless enum (EnumDecl::adt_tagless,
/// stamped by EnumLayoutLowering) or a plain_enum_zero_sized one. A type
/// without the mark, an imported empty class among them, keeps the
/// backend's own size.
pub fn zst_marked(d: *Decl?) -> bool {
    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
    if en != &null {
        return en->adt_tagless || plain_enum_zero_sized(en)
    }

    return zst_decl_verdict(d) != ZstVerdict::No
}

/// `d` itself names a zero-sized helper in its definition: it is
/// zst_marked, its payloads sit in the empty stores
/// (EnumDecl::adt_unstored_payloads), or a field of it is not stored as its
/// type (zst_field_form). Types nested in `d` are asked on their own.
pub fn zst_decl_uses_helpers(d: *Decl?) -> bool {
    if d == &null {
        return false
    }

    var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
    if zst_marked(d) || (en != &null && en->adt_unstored_payloads) {
        return true
    }

    var fs = decl_fields(d)
    for var i: usize = 0; i < fs.size(); ++i {
        if !is_null_addr(fs[i]) && zst_field_form(fs[i]) != ZstFieldForm::Plain {
            return true
        }
    }

    // a payload field of an enum: its variants' stored fields, which
    // decl_fields does not list
    if en != &null {
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || v->is_pack_expansion {
                continue
            }

            var ps = variant_stored_payload(v)
            for var j: usize = 0; j < ps.size(); ++j {
                if !is_null_addr(ps[j]) && zst_field_form(ps[j]) != ZstFieldForm::Plain {
                    return true
                }
            }
        }
    }

    return false
}
