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
///     No diagnostics here: a refusal comes back as SC081E's text, and the
///     const receiver test goes through OverloadResolution, which reports
///     at the place it is given unless the caller suppresses it.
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

import AST::Context::SymbolTable::DeclName
import AST::EnumNiche::enum_niche_kind
import AST::LangItems::{
    FormatKind,
    LangMembers,
    format_kind_of,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    canon_unqual,
    is_c_character,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    FunctionDecl,
    StructDecl,
}
import AST::Node::PrimaryExpressions::FormatHole
import AST::Node::Types::FixedArrayType
import AST::OperatorFacts::OperatorFacts
import Location::SourceRange::SourceRange
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::LaneRules::as_lane
import Sema::Type::OverloadResolution::{
    ArgInfo,
    OverloadResolution,
    OvlCallScope,
    OvlOutcome,
    OvlResult,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The caller's typing state, borrowed: `ml` must have its extension
/// index built (MemberLookup::index_extensions), or an extension's `repr`
/// is not found.
pub class FormatRule {
    priv var sc:  *SemaContext
    priv var tu:  *TypeUtil
    priv var ml:  *MemberLookup
    priv var ovl: *OverloadResolution

    fn FormatRule(self,
                  sc:  *SemaContext,
                  tu:  *TypeUtil,
                  ml:  *MemberLookup,
                  ovl: *OverloadResolution) {
        self.sc  = sc
        self.tu  = tu
        self.ml  = ml
        self.ovl = ovl
    }

    /// The put row for a hole's value type `v` (a value type: no
    /// reference). A record leaves `kind` as None with its candidates in
    /// `repr` / `conv`; the caller ranks them (ranked). A value whose type is
    /// a generic body's comes back `deferred`. False when `v` has no
    /// formatter: `why` is SC081E's text, or empty when the type was refused
    /// already (a plain enum over a type with no put).
    fn classify(self,
                v:    *Type,
                h:    *FormatHole,
                repr: *(*Decl?),
                conv: *(*Decl?),
                why:  *string) -> bool {
        // A bounds-checked parameter formats through what its bounds grant
        // (Compiler/Spec/Generics.md#decisions): a `repr` or `op as` requirement returning string,
        // called through the witness like any other requirement.
        var *cg? = self.tu->checked_head(v)
        if cg != &null {
            self.string_conv(v, repr, conv)
            // No bound grants a string: the instance's own type decides.
            if *repr == &null && *conv == &null {
                h->deferred = true
            }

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
            // A plain enum prints its discriminant until the synthesized repr exists.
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

        self.string_conv(v, repr, conv)
        return true // kind stays None; the caller ranks.
    }

    /// A record hole's conversion, of classify's `repr` / `conv`: `repr`,
    /// then `op as`; `?` (`debug`) skips `op as`, since it asks for the repr
    /// form or nothing. Null: the hole prints the value's address.
    static fn ranked(repr: *Decl?, conv: *Decl?, debug: bool) -> *Decl? {
        if repr != &null {
            return repr
        }

        if conv != &null && !debug {
            return conv
        }

        return &null
    }

    /// `fn repr(self) -> string` and `fn op as(self) -> string` on `v`, own
    /// members and extensions alike, in that order of preference
    /// (OperatorFacts::fmt_conv, which a generic hole's instance shares).
    fn string_conv(self, v: *Type, repr: *(*Decl?), conv: *(*Decl?)) {
        var s: *Type? = self.tu->string_type()
        // A bounds-checked parameter's members are its bounds' requirements.
        var scopes: [*Type]
        if self.tu->checked_head(v) != &null {
            scopes = Substitution(self.sc).bound_ifaces(v)
        } else {
            scopes.push(v)
        }

        var imm = self.sc->imm_table()->intern_ident_copy(LangMembers::repr())

        var cands: [*Decl]
        for var k: usize = 0; k < scopes.size(); ++k {
            self.ml->lookup(scopes[k], DeclName::ident(imm), &cands)
        }

        for var i: usize = 0; i < cands.size(); ++i {
            var f: *FunctionDecl? = dyn_cast<FunctionDecl>(cands[i])
            if OperatorFacts::fmt_conv(f) != 1 || !self._returns(unwrap!(f), s) {
                continue
            }

            *repr = cands[i]
            break
        }

        cands.clear()
        for var k: usize = 0; k < scopes.size(); ++k {
            self.ml->lookup(
                scopes[k],
                DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
                &cands,
            )
        }

        for var i: usize = 0; i < cands.size(); ++i {
            var f: *FunctionDecl? = dyn_cast<FunctionDecl>(cands[i])
            if OperatorFacts::fmt_conv(f) != 2 || !self._returns(unwrap!(f), s) {
                continue
            }

            *conv = cands[i]
            break
        }
    }

    /// A record hole with no `repr()` and no `op as` string on a struct `v`
    /// prints the struct's fields, `Name { a: 1, b: "x" }` in declared order,
    /// each as its own hole would in its `?` form (InterfaceEmitter::_fmt_fields):
    /// when every stored field prints (_field_prints). Otherwise, and for a
    /// class, a union, an ADT payload or a tuple, the address prints. A field whose
    /// type is a generic body's is the instance's, as a deferred hole is.
    fn prints_fields(self, v: *Type) -> bool {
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

            var *ft? = self.tu->as_value(canon_unqual(unwrap!(f->type_)->canonical))
            if ft == &null || !self._field_prints(unwrap!(ft)) {
                return false
            }
        }

        return true
    }

    /// A field of type `ft` prints among a struct's fields: as its own hole
    /// would, a struct with no conversion as its fields in turn, a `T?` as
    /// its value or `null` and a fixed array as its elements in brackets
    /// (LowerTargets::fmt_dyn's rows), when the value or element prints.
    priv fn _field_prints(self, ft: *Type) -> bool {
        var *inner? = self.tu->nullable_inner(ft)
        if inner != &null {
            var *iv? = self.tu->as_value(inner)
            return iv != &null && self._field_prints(unwrap!(iv))
        }

        var *fa? = dyn_cast_if_present<FixedArrayType>(canon_unqual(ft))
        if fa != &null {
            var *ev? = self.tu->as_value(fa->element)
            return ev != &null && self._field_prints(unwrap!(ev))
        }

        var h = FormatHole{}
        h.kind     = FormatKind::None
        h.spec     = 0
        h.put      = &null
        h.conv     = &null
        h.cast_to  = &null
        h.by_addr  = false
        h.deferred = false
        var repr: *Decl? = null
        var conv: *Decl? = null
        var why          = ""
        if !self.classify(ft, &h, &repr, &conv, &why) {
            return false
        }

        return h.kind != FormatKind::None
            || h.deferred
            || repr != &null
            || conv != &null
            || !isa_and_present<StructDecl>(
                NameLookup::representative(self.tu->record_decl(ft)),
            )
            || self.prints_fields(ft)
    }

    /// Whether the conversion `f` a hole picked takes the value of type `t`
    /// (qualifiers kept): the hole calls it as `x.repr()` would, so on a
    /// const value a method whose `self` is not const is SC063E at `at`,
    /// noted at `f`, and the hole never falls back to the address form. A
    /// bound's requirement is the witness's to call.
    fn conv_takes(self, at: SourceRange, t: *Type, f: *Decl) -> bool {
        var v: *Type? = self.tu->as_value(t)
        if !self.tu->const_object(t) || v == &null || self.tu->checked_head(v) != &null {
            return true
        }

        var one: [*Decl]
        one.push(f)
        var none: [ArgInfo]
        var name            = FormatRule::conv_name(f)
        var r               = OvlResult()
        {
            var _ctx = OvlCallScope(self.ovl)
            _ctx.own_call()
            r = self.ovl->resolve(
                unsafe &one,
                unsafe &none,
                true,
                at,
                name.copy(),
                self.sc->types->qualified(v, QUAL_CONST),
            )
        }

        return r.outcome != OvlOutcome::NoViable
    }

    /// How a hole's call of the conversion `f` is named: `repr` or `op as`.
    static fn conv_name(f: *Decl) -> string {
        var *fd? = dyn_cast<FunctionDecl>(f)
        if fd != &null && fd->is_operator {
            return "op as"
        }

        return LangMembers::repr()
    }

    priv fn _returns(self, f: *FunctionDecl, t: *Type?) -> bool {
        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return false
        }

        return canon_unqual(unwrap!(f->return_type)->canonical) == canon_unqual(t)
    }
}
