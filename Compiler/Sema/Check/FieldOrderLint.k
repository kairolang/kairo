/// --- The Kairo Project ------------------- Sema/Check/FieldOrderLint.k --- ///
///
/// Warn when a record's declared field order wastes padding that another
/// order removes, and name that order.
///
///   \detail
///     A struct, class or enum variant payload is laid out as C++ lays out
///     its fields: in declaration order, each at its alignment. A field
///     after a narrower one can leave a gap:
///
///         struct S { var a: u8; var b: u64; var c: u8 }   // 24 bytes
///
///     The same fields ordered by alignment, then size, both descending
///     (a stable sort, so equal fields keep their order), have no gap
///     between them, which no order beats: the size is the fields' sum
///     rounded up to the record's alignment. The warning fires when that
///     order is smaller than the declared one, says both sizes, and its
///     note lists the order:
///
///         'S' is 24 bytes; ordered by alignment it would be 16
///         note: order the fields b, a, c
///
///     Both sizes are multiples of the record's alignment, so any saving
///     is at least one alignment step; padding the better order only moves
///     (`{u8, u64}` is 16 bytes either way) is no saving and is silent.
///
///     An ADT variant's payload whose tag sits in the payloads' common
///     prefix starts after the tag (EnumLayoutQuery::payload_start), so
///     every order is measured from there, and the narrowest-first order,
///     which fills the gap behind the tag, is tried as well; the smaller
///     is suggested.
///
///     An enum is as large as its widest payload, so a payload is reported
///     only when reordering lowers that maximum: each payload wider than
///     the smallest maximum the better orders reach is reported, and a
///     narrower payload whose own size would drop is not.
///
///   \par What is NOT warned
///     - A union: its members overlap; order is no layout.
///     - `@packed` or `@align` on the record or any field: the layout is
///       the one asked for.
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
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Token::Token::Token

/// Field `a` goes before field `b` in the better order: wider alignment
/// first, then the larger size.
fn before(a: usize, b: usize, const sizes: [u64], const aligns: [u64]) -> bool {
    if aligns[a] != aligns[b] {
        return aligns[a] > aligns[b]
    }

    return sizes[a] > sizes[b]
}

fn round_up(n: u64, a: u64) -> u64 {
    if a <= 1 {
        return n
    }

    return (n + a - 1) / a * a
}

/// The pass. Read-only: emits warnings, writes nothing to the AST.
pub class FieldOrderLint {
    pub var  sc: *SemaContext
    priv var _q: EnumLayoutQuery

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

        var *items = &tu->program->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Decl {
                self._walk(item.as_decl())
            }
        }
    }

    priv fn _walk(self, d: unsafe *Decl) {
        if d == &null || d->is_poisoned() {
            return
        }

        var unsafe *sd = dyn_cast<StructDecl>(d)
        var unsafe *cd = dyn_cast<ClassDecl>(d)
        var unsafe *en = dyn_cast<EnumDecl>(d)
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

    /// `d` itself, or any of its fields, asks for a layout of its own.
    priv fn _pinned(self, d: unsafe *Decl, const fields: [unsafe *FieldDecl]) -> bool {
        if AttrFacts::is_packed(d) || AttrFacts::align_of(d) != 0 {
            return true
        }

        for var i: usize = 0; i < fields.size(); ++i {
            if AttrFacts::align_of(unsafe (fields[i] as unsafe *Decl)) != 0 {
                return true
            }
        }

        return false
    }

    priv fn _check_record(self, d: unsafe *Decl, name: Token) {
        if d->is_implicit || decl_is_imported(d) || !name.range.is_valid() {
            return
        }

        // The definition is reported, once; a forward declaration of it
        // would measure the same fields under the wrong name and attributes.
        if NameLookup::representative(d) != d {
            return
        }

        var fields: [unsafe *FieldDecl]
        var sizes:  [u64]
        var aligns: [u64]
        if !self._q.record_fields(
            d,
            unsafe &fields,
            unsafe &sizes,
            unsafe &aligns,
        ) {
            return
        }

        if self._pinned(d, fields) {
            return
        }

        var nm = self.sc->ctx->get_spelling(name)
        self._judge(f"'{nm}'", name.range, fields, sizes, aligns, 0, 1)
    }

    priv fn _check_enum(self, en: unsafe *EnumDecl) {
        if !en->is_adt || en->is_implicit || en->has_ffi_linkage() || decl_is_imported(en) {
            return
        }

        if decl_generic_params(en).size() > 0 {
            return
        }

        if NameLookup::representative(unsafe (en as unsafe *Decl)) != unsafe (en as unsafe *Decl) {
            return
        }

        if AttrFacts::is_packed(en) || AttrFacts::align_of(en) != 0 {
            return
        }

        var start: u64 = 0
        var sal:   u64 = 1
        if !self._q.payload_start(en, unsafe &start, unsafe &sal) {
            return
        }

        // The enum is as large as its widest payload, so a payload's better
        // order pays only when it lowers that maximum. Every payload is
        // measured first, as declared and in its best order; one whose size
        // the compiler does not compute leaves the enum's size unknown.
        var was_of:     [u64]
        var widest:     u64   = 0
        var widest_now: u64   = 0
        for var i: usize = 0; i < en->variants.size(); ++i {
            var unsafe *v                          = en->variants[i]
            var        fields: [unsafe *FieldDecl]
            var        sizes:  [u64]
            var        aligns: [u64]
            if !self._payload(v, &fields, &sizes, &aligns) {
                return
            }

            var declared: [usize]
            for var j: usize = 0; j < fields.size(); ++j {
                declared.push(j)
            }

            var was = self._size(declared, sizes, aligns, start, sal)
            var now = was
            if self._may_gain(fields.size(), start)
                && !self._pinned(unsafe (v as unsafe *Decl), fields) {
                var best = self._best(sizes, aligns, start, sal)
                var size = self._size(best, sizes, aligns, start, sal)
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

            var unsafe *v                          = en->variants[i]
            var        fields: [unsafe *FieldDecl]
            var        sizes:  [u64]
            var        aligns: [u64]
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
            )
        }
    }

    /// A variant's payload fields with their sizes and alignments; false
    /// for a variant the layout cannot be computed for (poisoned, a pack
    /// expansion, a field of a type the compiler does not size).
    priv fn _payload(self,
                     v:      unsafe *EnumVariantDecl,
                     fields: *[unsafe *FieldDecl],
                     sizes:  *[u64],
                     aligns: *[u64]) -> bool {
        if v == &null || v->is_poisoned() || v->is_pack_expansion {
            return false
        }

        for var j: usize = 0; j < v->payload.size(); ++j {
            var unsafe *f      = v->payload[j]
            var        fs: u64 = 0
            var        fa: u64 = 0
            if f == &null || !self._q.size_of(f->type_, unsafe &fs, unsafe &fa) {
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

    /// The order the warning suggests: alignment, then size, both
    /// descending (stable, so equal fields keep their order). After a tag
    /// in the common prefix, the widest-first order leaves the gap behind
    /// the tag and narrowest-first fills it; the smaller of the two is
    /// returned, widest-first on a tie.
    priv fn _best(self, const sizes: [u64], const aligns: [u64], start: u64, sal: u64) -> [usize] {
        var better: [usize]
        for var i: usize = 0; i < sizes.size(); ++i {
            var at = better.size()
            while at > 0 && before(i, better[at - 1], sizes, aligns) {
                at -= 1
            }

            better.insert(at, i)
        }

        if start > 0 {
            var rising: [usize]
            for var i: usize = 0; i < sizes.size(); ++i {
                var at = rising.size()
                while at > 0 && aligns[i] < aligns[rising[at - 1]] {
                    at -= 1
                }

                rising.insert(at, i)
            }

            if self._size(rising, sizes, aligns, start, sal) < self._size(
                better,
                sizes,
                aligns,
                start,
                sal,
            ) {
                return rising
            }
        }

        return better
    }

    /// Lay `fields` out in `order` from offset `start` at alignment `sal`,
    /// as C++ does: each at its alignment, the whole rounded to the widest.
    priv fn _size(self,
                  const order:  [usize],
                  const sizes:  [u64],
                  const aligns: [u64],
                  start:        u64,
                  sal:          u64) -> u64 {
        var off = start
        var al  = sal
        for var i: usize = 0; i < order.size(); ++i {
            var k = order[i]
            off = round_up(off, aligns[k]) + sizes[k]
            if aligns[k] > al {
                al = aligns[k]
            }
        }

        return round_up(off, al)
    }

    priv fn _judge(self,
                   const what:   string,
                   name:         SourceRange,
                   const fields: [unsafe *FieldDecl],
                   const sizes:  [u64],
                   const aligns: [u64],
                   start:        u64,
                   sal:          u64) {
        if !self._may_gain(fields.size(), start) {
            return
        }

        var declared: [usize]
        for var i: usize = 0; i < fields.size(); ++i {
            declared.push(i)
        }

        var better = self._best(sizes, aligns, start, sal)
        var was    = self._size(declared, sizes, aligns, start, sal)
        var now    = self._size(better, sizes, aligns, start, sal)
        if now >= was {
            return
        }

        var list = ""
        for var i: usize = 0; i < better.size(); ++i {
            if i > 0 {
                list.push_str(", ")
            }

            list.push_str(self.sc->ctx->get_spelling(fields[better[i]]->name))
        }

        var b = self.sc->diag->report(
            DiagID::OPT003W,
            name.start,
            f"{what} is {was} bytes; ordered by alignment it would be {now}",
        )

        b.first(name, f"{was - now} bytes smaller with the fields reordered")
        var unsafe *f0 = fields[0]
        b.note(
            DiagCode(DiagID::OPT003N),
            f0->name.range.start,
            f"order the fields {list}",
        )->child_first(f0->name.range)

        b.emit()
    }
}
