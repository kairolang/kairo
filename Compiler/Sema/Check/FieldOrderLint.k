/// --- The Kairo Project ------------------- Sema/Check/FieldOrderLint.k --- ///
///
/// Warn when a record's stored field order wastes padding that another
/// order removes and the compiler may not pick that order itself, and
/// name the order.
///
///   \detail
///     A struct, class or enum variant payload is laid out field by field,
///     each at its alignment. A field after a narrower one can leave a gap:
///
///         struct S { var a: u8; var b: u64; var c: u8 }   // 24 bytes as declared
///
///     The compiler stores the fields of most records in the order that
///     leaves the least padding (EnumLayoutQuery::field_plan, payload_order;
///     `S` above is stored b, a, c: 16 bytes), so such a record needs no
///     warning. Some records keep an order the compiler may not change:
///     one with `@align` on it or on a field, one with a field whose
///     default runs code (no field crosses it), one with a field of a type
///     that has a constructor or a destructor, or a field the order is not
///     decided over (an ADT, a `T?` that is no pointer), and an enum
///     payload with a field that is not plain bytes. Where such a record,
///     as stored, is larger than its fields in the order
///     field_order_pick gives them when all may move, the warning says
///     both sizes and its note lists that order:
///
///         'S' is 24 bytes; ordered by alignment it would be 16
///         note: order the fields b, a, c
///
///     Both orders come from the one picker the layout uses
///     (Optimize/FieldOrder.k), and the stored order from the one plan
///     every emitter reads, so the warning measures the record as it is
///     laid out.
///
///     Both sizes are multiples of the record's alignment, so any saving
///     is at least one alignment step; padding the better order only moves
///     (`{u8, u64}` is 16 bytes either way) is no saving and is silent.
///
///     An ADT variant's payload whose tag sits in the payloads' common
///     prefix starts after the tag (EnumLayoutQuery::payload_start), so
///     every order is measured from there.
///
///     An enum is as large as its widest payload, so a payload is reported
///     only when reordering lowers that maximum: each payload wider than
///     the smallest maximum the better orders reach is reported, and a
///     narrower payload whose own size would drop is not.
///
///   \par -Wfield-order
///     Reports every record whose declared order wastes padding, the ones
///     the compiler stores in a better order too: for those the warning
///     says the declared size and the stored one, and its note the stored
///     order.
///
///         'S' is 24 bytes in declaration order; its fields are stored reordered, in 16
///         note: stored in the order b, a, c
///
///   \par What is NOT warned
///     - A union: its members overlap; order is no layout.
///     - `@packed`: the record has no padding.
///     - An FFI record (`ffi "c"` / `ffi "c++"`, or one imported from a
///       header): its order is the C or C++ declaration's.
///     - A generic record or enum, and a pack-expanded variant: field
///       sizes depend on the arguments.
///     - A class with a base or a virtual method: only clang lays those
///       out (EnumLayoutQuery's layout twins).
///     - A record with a field whose size the compiler does not compute
///       (a C++ type, a union, an instance of a generic record); for an
///       enum, any payload with such a field, since the enum's size is
///       then unknown.
///     - Records the compiler mints (ADT layouts, tuples, closures).
///     - A forward declaration: its definition is the one reported.
///     - Library code (SemaContext::in_library): no user can reorder it.
///     - A record declared inside a function body: the walk covers the
///       declaration scopes only.
///
///   The warning is OPT003W, its note OPT003N.
///
///   Phase: after the lowerings and EnumLayoutQuery::sweep, so every ADT
///   is laid out and every `T?` has its record; it reads only the
///   declarations the user wrote.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    dc_of,
    decl_generic_params,
    decl_is_imported,
    variant_stored_payload,
}
import AST::Node::Base::Decl
import AST::Node::Casting::dyn_cast
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    StructDecl,
}
import AST::Node::Program::TopLevelKind
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Optimize::FieldOrder::{
    field_free,
    field_order_declared,
    field_order_pick,
    field_order_size,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Token::Token::Token

/// The pass. Read-only: emits warnings, writes nothing to the AST.
pub class FieldOrderLint {
    pub var  sc: *SemaContext
    priv var _q: EnumLayoutQuery
    /// -Wfield-order: the records the compiler reorders itself are
    /// reported too.
    priv var _all: bool = false

    fn FieldOrderLint(self, sc: *SemaContext) {
        self.sc = sc
        self._q = EnumLayoutQuery(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        if self.sc->in_library() {
            return
        }

        var *ci = self.sc->ctx->ci
        self._all = ci != &null && ci->diag.wfield_order
        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Decl {
                self._walk(item.as_decl())
            }
        }
    }

    priv fn _walk(self, d: *Decl?) {
        if d == &null || d->is_poisoned() {
            return
        }

        var *sd? = dyn_cast<StructDecl>(d)
        var *cd? = dyn_cast<ClassDecl>(d)
        var *en? = dyn_cast<EnumDecl>(d)
        if sd != &null && !sd->has_ffi_linkage() && !sd->is_adt_payload {
            self._check_record(d, sd->name)
        } else if cd != &null && !cd->has_ffi_linkage() {
            self._check_record(d, cd->name)
        } else if en != &null {
            self._check_enum(en)
        }

        var *dc? = dc_of(d)
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._walk(*dc->dc_decls.get(i))
        }
    }

    /// Each field's alignment raised to its own `@align`, as the layout
    /// raises it (EnumLayoutQuery::_record_extent).
    priv fn _field_aligns(self, const fields: [*FieldDecl], @inout aligns: [u64]) {
        for var i: usize = 0; i < fields.size(); ++i {
            var fal = AttrFacts::align_of(unsafe (fields[i] as *Decl))
            if fal > aligns[i] {
                aligns[i] = fal
            }
        }
    }

    priv fn _check_record(self, d: *Decl, name: Token) {
        if d->is_implicit || decl_is_imported(d) || !name.range.is_valid() {
            return
        }

        // The definition is reported, once; a forward declaration of it
        // would measure the same fields under the wrong name and attributes.
        if NameLookup::representative(d) != d {
            return
        }

        // A packed record has no padding to save.
        if AttrFacts::is_packed(d) {
            return
        }

        var fields: [*FieldDecl]
        var sizes:  [u64]
        var aligns: [u64]
        if !self._q.record_fields(d, &fields, &sizes, &aligns) {
            return
        }

        self._field_aligns(fields, &aligns)
        var want = AttrFacts::align_of(d)
        var plan = self._q.field_plan(d)
        var nm   = self.sc->ctx->get_spelling(name)
        self._judge(
            f"'{nm}'",
            name.range,
            fields,
            sizes,
            aligns,
            0,
            if (want > 1) => (want) else => 1,
            plan.order,
        )
    }

    priv fn _check_enum(self, en: *EnumDecl) {
        if !en->is_adt || en->is_implicit || en->has_ffi_linkage() || decl_is_imported(en) {
            return
        }

        if decl_generic_params(en).size() > 0 {
            return
        }

        if NameLookup::representative(en) != en {
            return
        }

        if AttrFacts::is_packed(en) || AttrFacts::align_of(en) != 0 {
            return
        }

        var start: u64 = 0
        var sal:   u64 = 1
        if !self._q.payload_start(en, &start, &sal) {
            return
        }

        // The enum is as large as its widest payload, so a payload's better
        // order pays only when it lowers that maximum. Every payload is
        // measured first, as stored and in its best order; one whose size
        // the compiler does not compute leaves the enum's size unknown.
        // Under -Wfield-order the declared order is what is measured.
        var was_of:     [u64]
        var widest:     u64   = 0
        var widest_now: u64   = 0
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v                   = en->variants[i]
            var fields: [*FieldDecl]
            var sizes:  [u64]
            var aligns: [u64]
            if !self._payload(v, &fields, &sizes, &aligns) {
                return
            }

            var as_is = if (self._all) => (field_order_declared(fields.size()))
                        else => self._stored(v, fields)
            var was = field_order_size(as_is, sizes, aligns, start, sal)
            var now = was
            if self._may_gain(fields.size(), start) && !self._pinned(fields) {
                var size = field_order_size(
                    self._best(sizes, aligns, start),
                    sizes,
                    aligns,
                    start,
                    sal,
                )

                if size < now {
                    now = size
                }
            }

            was_of.push(was)
            if was > widest {
                widest = was
            }

            if now > widest_now {
                widest_now = now
            }
        }

        if widest_now >= widest {
            return
        }

        // Each payload wider than the smallest reachable maximum has to be
        // reordered for the enum to shrink; a narrower one is left alone.
        var enm = self.sc->ctx->get_spelling(en->name)
        for var i: usize = 0; i < en->variants.size(); ++i {
            if was_of[i] <= widest_now {
                continue
            }

            var *v                   = en->variants[i]
            var fields: [*FieldDecl]
            var sizes:  [u64]
            var aligns: [u64]
            if !self._payload(v, &fields, &sizes, &aligns) {
                return
            }

            var vnm = self.sc->ctx->get_spelling(v->name)
            self._judge(
                f"the payload of '{enm}::{vnm}'",
                v->name.range,
                fields,
                sizes,
                aligns,
                start,
                sal,
                self._stored(v, fields),
            )
        }
    }

    /// A payload field asks for a layout of its own.
    priv fn _pinned(self, const fields: [*FieldDecl]) -> bool {
        for var i: usize = 0; i < fields.size(); ++i {
            if AttrFacts::align_of(unsafe (fields[i] as *Decl)) != 0 {
                return true
            }
        }

        return false
    }

    /// The order `v`'s payload struct stores `fields` (its payload, as
    /// declared) in, as positions in `fields`.
    priv fn _stored(self, v: *EnumVariantDecl, const fields: [*FieldDecl]) -> [usize] {
        var out:   [usize]
        var stored         = variant_stored_payload(v)
        for var i: usize = 0; i < stored.size(); ++i {
            for var k: usize = 0; k < fields.size(); ++k {
                if fields[k] == stored[i] {
                    out.push(k)
                    break
                }
            }
        }

        if out.size() != fields.size() {
            return field_order_declared(fields.size())
        }

        return out
    }

    /// A variant's payload fields with their sizes and alignments; false
    /// for a variant the layout cannot be computed for (poisoned, a pack
    /// expansion, a field of a type the compiler does not size).
    priv fn _payload(self,
                     v:      *EnumVariantDecl?,
                     fields: *[*FieldDecl],
                     sizes:  *[u64],
                     aligns: *[u64]) -> bool {
        if v == &null || v->is_poisoned() || v->is_pack_expansion {
            return false
        }

        for var j: usize = 0; j < v->payload.size(); ++j {
            var *f      = v->payload[j]
            var fs: u64 = 0
            var fa: u64 = 0
            if f == &null || !self._q.size_of(f->type_, &fs, &fa) {
                return false
            }

            fields->push(f)
            sizes->push(fs)
            aligns->push(fa)
        }

        return true
    }

    /// Whether any order can beat the declared one. From offset 0, two
    /// fields have one gap at most, and either order keeps it: the
    /// narrower one's padding moves to the end. Behind a tag, two can
    /// gain: `{y: u64, x: u8}` after a u8 tag is 24 bytes, x first 16.
    priv fn _may_gain(self, n: usize, start: u64) -> bool {
        return n >= 3 || (n == 2 && start > 0)
    }

    /// The order the warning suggests: the one the layout picks for these
    /// fields when every one of them may move (field_order_pick).
    priv fn _best(self, const sizes: [u64], const aligns: [u64], start: u64) -> [usize] {
        var kinds: [u8]
        for var i: usize = 0; i < sizes.size(); ++i {
            kinds.push(field_free())
        }

        return field_order_pick(kinds, sizes, aligns, start)
    }

    priv fn _names(self, const fields: [*FieldDecl], const order: [usize]) -> string {
        var list = ""
        for var i: usize = 0; i < order.size(); ++i {
            if i > 0 {
                list.push_str(", ")
            }

            list.push_str(self.sc->ctx->get_spelling(fields[order[i]]->name))
        }

        return list
    }

    /// `stored`: the order the fields are stored in, as positions in
    /// `fields`.
    priv fn _judge(self,
                   const what:   string,
                   name:         SourceRange,
                   const fields: [*FieldDecl],
                   const sizes:  [u64],
                   const aligns: [u64],
                   start:        u64,
                   sal:          u64,
                   const stored: [usize]) {
        if !self._may_gain(fields.size(), start) {
            return
        }

        var better = self._best(sizes, aligns, start)
        var was = field_order_size(
            field_order_declared(fields.size()),
            sizes,
            aligns,
            start,
            sal,
        )

        var held = field_order_size(stored, sizes, aligns, start, sal)
        var now  = field_order_size(better, sizes, aligns, start, sal)
        var *f0  = fields[0]
        if held > now {
            // The stored order still wastes padding the compiler may not
            // remove itself.
            var b = self.sc->diag->report(
                DiagID::OPT003W,
                name.start,
                f"{what} is {held} bytes; ordered by alignment it would be {now}",
            )

            var list = self._names(fields, better)
            b.first(
                name,
                f"{held - now} bytes smaller with the fields reordered",
            )

            b.note(
                DiagCode(DiagID::OPT003N),
                f0->name.range.start,
                f"order the fields {list}",
            )->child_first(f0->name.range)

            b.emit()
            return
        }

        if !self._all || held >= was {
            return
        }

        var b = self.sc->diag->report(
            DiagID::OPT003W,
            name.start,
            f"{what} is {was} bytes in declaration order; its fields are stored reordered, in {held}",
        )

        var list = self._names(fields, stored)
        b.first(name, f"{was - held} bytes saved by the stored order")
        b.note(
            DiagCode(DiagID::OPT003N),
            f0->name.range.start,
            f"stored in the order {list}",
        )->child_first(f0->name.range)

        b.emit()
    }
}
