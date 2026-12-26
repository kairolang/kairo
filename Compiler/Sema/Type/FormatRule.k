/// --- The Kairo Project ---------------------- Sema/Type/FormatRule.k --- ///
///
/// What an f-string hole of a given value type formats with, and why a
/// type has no formatter.
///
///   \detail
///     One rule for two callers: LiteralTyping, for a hole whose type is
///     known where the f-string is typed, and ExtentInstanceCheck, for a
///     deferred hole (FormatHole::deferred) at each live instance of its
///     generic body, where the instance's type is substituted in. A deferred
///     hole follows its instance's rule (Compiler/Spec/FormatStrings.md), so
///     both ask this class and only the reporting differs.
///
///     A record's conversion is the function of the builtin interface it
///     conforms to: `Repr`, then `ToString`. Whether it conforms is
///     ConformanceChecking's answer, so a hole takes what a bound takes.
///
///     No diagnostics here: a refusal comes back as SC081E's text, and a
///     method that has the interface's name and does not fit it as the row
///     ConformanceChecking::report_miss reports.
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

import AST::Context::InstantiationRegistry::ConformanceRow
import AST::EnumNiche::enum_niche_kind
import AST::LangItems::{
    FormatKind,
    WellKnownType,
    format_kind_of,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_unqual,
    is_c_character,
}
import AST::Node::Casting::{
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    StructDecl,
}
import AST::Node::PrimaryExpressions::FormatHole
import AST::Node::Types::FixedArrayType
import Sema::Check::Conformance::ConformanceChecking
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::LaneRules::as_lane
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The caller's typing state, borrowed.
pub class FormatRule {
    priv var sc: *SemaContext
    priv var tu: *TypeUtil

    fn FormatRule(self, sc: *SemaContext, tu: *TypeUtil) {
        self.sc = sc
        self.tu = tu
    }

    /// The put row for a hole's value type `v` (a value type: no
    /// reference). A record leaves `kind` as None: `conversion` says what it
    /// prints with. A value whose type is a generic body's comes back
    /// `deferred`. False when `v` has no formatter: `why` is SC081E's text, or
    /// empty when the type was refused already (a plain enum over a type with
    /// no put).
    fn classify(self, v: *Type, h: *FormatHole, why: *string) -> bool {
        // A bounds-checked parameter formats through what its bounds grant
        // (Compiler/Spec/Generics.md#decisions), called through the witness
        // like any other requirement.
        if self.tu->checked_head(v) != &null {
            var miss: *ConformanceRow? = null
            // No bound grants a string: the instance's own type decides.
            h->deferred = self.conversion(v, false, &miss) == &null
            return true
        }

        if v->is_dependent() {
            h->deferred = true
            return true
        }

        if self.tu->nullable_inner(v) != &null {
            *why = f"a value of type '{self.tu->str(v)}' has no formatter yet; test it and format the inner value"
            return false
        }

        if self.tu->pointee(v) != &null {
            h->kind    = FormatKind::Ptr
            h->cast_to = self.tu->builtin(BuiltinKind::USize)
            return true
        }

        // A lane vector or mask prints its lanes as a list, each as the lane
        // type's own hole would print it, with the hole's spec.
        var *lv? = as_lane(v)
        if lv != &null {
            h->kind = format_kind_of(
                if (lv->is_mask) => (BuiltinKind::Bool) else => lv->lane,
            )

            h->lanes = lv->lanes
            return h->kind != FormatKind::COUNT
        }

        var bk = self.tu->kind_of(v)
        // C's `char` prints its code, as u8 (0..=255 on every target, signed
        // char or not): it is a C character, and Kairo's text type is string.
        // The other C character types likewise print their code unsigned:
        // char8_t as u8, char16_t as u16, wchar_t as u32 (a 16-bit one
        // zero-extends, a signed 32-bit one reads as the same bits).
        if is_c_character(bk) {
            var ck = BuiltinKind::U8
            var fk = FormatKind::U8
            if bk == BuiltinKind::CChar16 {
                ck = BuiltinKind::U16
                fk = FormatKind::U16
            }

            if bk == BuiltinKind::CWChar {
                ck = BuiltinKind::U32
                fk = FormatKind::U32
            }

            h->kind    = fk
            h->cast_to = self.tu->builtin(ck)
            return true
        }

        if bk != BuiltinKind::COUNT {
            var fk = format_kind_of(bk)
            if fk == FormatKind::COUNT {
                *why = f"a value of type '{self.tu->str(v)}' cannot be formatted"
                return false
            }

            h->kind = fk
            return true
        }

        if self.tu->is_string(v) {
            h->kind = FormatKind::String
            return true
        }

        var *d? = self.tu->record_decl(v)
        if d == &null {
            *why = f"a value of type '{self.tu->str(v)}' has no formatter"
            if isa_and_present<FixedArrayType>(canon_unqual(v)) {
                why->push_str("; format its elements")
            }

            return false
        }

        var en: *EnumDecl? = dyn_cast_if_present<EnumDecl>(
            NameLookup::representative(d),
        )

        if en != &null && !unwrap!(en)->is_adt {
            // A plain enum prints its discriminant.
            var under: *Type? = null
            var en_u:  *Type? = en->underlying
            if en_u != &null && unwrap!(en_u)->canonical != &null {
                under = canon_unqual(unwrap!(en_u)->canonical)
            }

            if under == &null {
                under = self.tu->builtin(enum_niche_kind(unwrap!(en)))
            }

            h->kind    = format_kind_of(self.tu->kind_of(under))
            h->cast_to = under
            return h->kind != FormatKind::COUNT
        }

        return true // kind stays None: a record.
    }

    /// The function that gives the text of a record `v`: the one its
    /// conformance to `Repr` rests on, else to `ToString`, own members and
    /// extensions alike. `?` (`debug`) asks for the repr form, so only for
    /// `Repr`. Null when `v` conforms to neither.
    ///
    /// `miss` is set, and null returned, when an interface asked for is
    /// missed by a method of `v` that has its name: the hole is an error,
    /// never the next choice.
    fn conversion(self, v: *Type, debug: bool, miss: *(*ConformanceRow?)) -> *Decl? {
        var *d? = self._asked(v, WellKnownType::Repr, miss)
        if d != &null || *miss != &null || debug {
            return d
        }

        return self._asked(v, WellKnownType::ToString, miss)
    }

    priv fn _asked(self, v: *Type, k: WellKnownType, miss: *(*ConformanceRow?)) -> *Decl? {
        var none:   [*Type]
        var *iface?         = self.tu->lang_record(k, &none)
        if iface == &null {
            return &null
        }

        var cc = ConformanceChecking(self.sc)
        if self.tu->checked_head(v) != &null {
            return cc.granted(v, unwrap!(iface))
        }

        var *row? = cc.asked(v, unwrap!(iface), miss)
        if row == &null || row->witnesses.size() == 0 {
            return &null
        }

        return row->witnesses[0]
    }

    /// A record hole with no `repr()` and no `op as` string on a struct `v`
    /// prints the struct's fields, `Name { a: 1, b: "x" }` in declared order,
    /// each as its own hole would in its `?` form (InterfaceEmitter::_fmt_fields):
    /// when every stored field prints (_field_prints). Otherwise, and for a
    /// class, a union, an ADT payload or a tuple, the address prints. A field whose
    /// type is a generic body's is the instance's, as a deferred hole is.
    /// `miss` as in `conversion`, for a field's type.
    fn prints_fields(self, v: *Type, miss: *(*ConformanceRow?)) -> bool {
        var *sd? = dyn_cast_if_present<StructDecl>(
            NameLookup::representative(self.tu->record_decl(v)),
        )

        if sd == &null
            || sd->is_implicit
            || sd->is_adt_payload
            || sd->is_null_type
            || sd->has_ffi_linkage() {
            return false
        }

        for var i: usize = 0; i < sd->fields.size(); ++i {
            var *f = sd->fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            if f->type_ == &null || unwrap!(f->type_)->canonical == &null || f->name.kind != TokenKind::LitIdentifier {
                return false
            }

            // An instance's field of a parameter's type is of its argument's.
            var *at? = self.tu->type_at(sd, self.tu->record_args(v), f->type_)
            if at == &null {
                at = f->type_
            }

            var *ft? = self.tu->as_value(canon_unqual(unwrap!(at)->canonical))

            if ft == &null || !self._field_prints(unwrap!(ft), miss) {
                return false
            }
        }

        return true
    }

    /// A field of type `ft` prints among a struct's fields: as its own hole
    /// would, a struct with no conversion as its fields in turn, a `T?` as
    /// its value or `null` and a fixed array as its elements in brackets
    /// (LowerTargets::fmt_dyn's rows), when the value or element prints.
    priv fn _field_prints(self, ft: *Type, miss: *(*ConformanceRow?)) -> bool {
        var *inner? = self.tu->nullable_inner(ft)
        if inner != &null {
            var *iv? = self.tu->as_value(inner)
            return iv != &null && self._field_prints(unwrap!(iv), miss)
        }

        var *fa? = dyn_cast_if_present<FixedArrayType>(canon_unqual(ft))
        if fa != &null {
            var *ev? = self.tu->as_value(fa->element)
            return ev != &null && self._field_prints(unwrap!(ev), miss)
        }

        var h = FormatHole{}
        h.kind     = FormatKind::None
        h.spec     = 0
        h.put      = &null
        h.conv     = &null
        h.cast_to  = &null
        h.by_addr  = false
        h.deferred = false
        var why = ""
        if !self.classify(ft, &h, &why) {
            return false
        }

        if h.kind != FormatKind::None || h.deferred || self.conversion(ft, false, miss) != &null {
            return true
        }

        return *miss == &null
            && (!isa_and_present<StructDecl>(
                NameLookup::representative(self.tu->record_decl(ft)),
            )
                || self.prints_fields(ft, miss))
    }
}
