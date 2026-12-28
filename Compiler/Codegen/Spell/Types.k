/// --- The Kairo Project ------------------------ Codegen/Spell/Types.k --- ///
///
///   Speller, part: types. A canonical type's C++ spelling, declarators,
///   values, function signatures and parameter types, and the names a type
///   reaches through a dependent qualifier.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::AttrFacts::AttrFacts
import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts
import AST::ExprFacts::{
    ffi_runtime_array,
    runtime_array_of,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::TypeKind::{
    TypeKind,
    to_string,
}
import AST::LangItems::{
    LowerTargets,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    LaneQueryType,
    LaneVectorType,
    QUAL_ATOMIC,
    QUAL_CONST,
    QUAL_VOLATILE,
    QualifiedType,
    RecordType,
    builtin_info,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    OpaqueFFIType,
    PackExpansionType,
    PointerType,
    TypeExpr,
    ValueOp,
    strip_nullables,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::PrimitiveLimits::PrimitiveLimits
import AST::ZeroSized::{
    ZstVerdict,
    zst_array_form,
    zst_verdict,
}
import Codegen::Spell::CPass
import Codegen::Spell::Constraints
import Codegen::Spell::Facts
import Codegen::Spell::Records
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::Speller
import Support::Ascii::has_at
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind
import Token::TokenText::TokenText

/// The reference the backend writes around a parameter's type
/// (Speller::param_pass). Top-level `const` is no part of a C++ function
/// type ([dcl.fct]/5), so `T` and `const T` are both Value.
pub enum ParamPass derives u8 {
    Value = 0,    ///< `T` or `const T`.
    Ref,          ///< `T&`.
    ConstRef,     ///< `const T&`, or an array's `const T (&)[N]`.
    RRef,         ///< `T&&`.
    Wrapped,      ///< `::__kairo_param<T>`.
    TypeParamRef, ///< `T const&` or `T&` of a type parameter, per instance.
    Pack,         ///< A parameter pack, its own spelling.
}

extend Speller {
    /// # Types

    /// C++ spelling of a canonical type. `subst` substitutes the primary's
    /// generic parameters with an instance's args (tier 3). Declarator
    /// shapes (arrays, function pointers) need a name to wrap; use decl().
    ///
    /// `scope` is the record whose class body the text is written in, or
    /// null. Inside it, its own nested types are named by leaf: the
    /// qualified form of a type nested in a class template needs the
    /// template's arguments, which a nested decl's canonical does not carry.
    /// It is the decl being emitted, never ambient state, so the text stays a
    /// function of that decl (InterfaceEmitter's ODR argument).
    fn _type(self, t: *Type?, subst: *InstanceEntry? = null, scope: *Decl? = null) -> string {
        return self.decl(t, "", subst, scope)
    }

    /// What a declaration of `t` with no initializer is built from when
    /// `{}` cannot build it (DeclFacts::list_init_refused, or a record that
    /// leaves a field unset, DeclFacts::type_keeps_unset): value_init's
    /// spelling. "" when `{}` builds it. Every no-initializer declaration
    /// site asks this one: a local, a global, a static field, a ctor slot.
    fn default_init(self,
                    t:     *Type?,
                    subst: *InstanceEntry? = null,
                    scope: *Decl? = null) -> string {
        if !DeclFacts::list_init_refused(t) && !self.keeps_unset(t) {
            return ""
        }

        return self.value_init(t, subst, scope)
    }

    /// `t` is a record type Kairo code builds with a part it spells out,
    /// where `{}` or `T()` would reach a default constructor its class does
    /// not have: DeclFacts::type_keeps_unset, or a dependent record that
    /// only some of its declarations keep a field unset of (dependent_unset). The
    /// class emission decides the same from record_keeps_unset of the
    /// declaration that serves the instance; every build site asks this.
    fn keeps_unset(self, t: *Type?) -> bool {
        return DeclFacts::type_keeps_unset(t) || Speller::dependent_unset(t, self._cg->instances)
    }

    /// The value-initializer of a `t` that DeclFacts::list_init_refused
    /// names: `T()` for the record, an array's every element listed
    /// (`{T(), T()}`), as C++ copy-initializes each element from its
    /// entry. `{}` would aggregate-initialize the record, and that
    /// copy-list-initializes a member whose default constructor is explicit.
    /// costs one `T()` per element: `[T; 100000]` spells 100000 of them.
    /// A record Kairo builds with a part it spells out
    /// (DeclFacts::type_keeps_unset) has its own form: _unset_build.
    fn value_init(self, t: *Type?, subst: *InstanceEntry? = null, scope: *Decl? = null) -> string {
        var *c? = if (t != &null && unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
        c = canon_unqual(c)
        if !isa_and_present<FixedArrayType>(c) {
            var ty = self._type(c, subst, scope)
            // the class C++ picks for the instance decides
            if Speller::dependent_unset(c, self._cg->instances) {
                var u = Speller::_member_type(
                    ty,
                    true,
                    LowerTargets::unset_ctor_tag(),
                    "",
                ) + "{}"
                var b = "[]() -> " + ty.copy() + " { if constexpr (" + self.has_unset_ctor(
                    ty,
                ) + ") { return "
                return b + ty.copy() + "(" + u + "); } else { return " + ty + "(); } }()"
            }

            if DeclFacts::type_keeps_unset(c) {
                return self._unset_build(unwrap!(c), ty)
            }

            return ty + "()"
        }

        var *a = cast<FixedArrayType>(unwrap!(c))
        var e  = self.value_init(a->element, subst, scope)
        var s  = "{"
        for var i: u64 = 0; i < a->size_bits; ++i {
            if i > 0 {
                s += ", "
            }

            s += e
        }

        return s + "}"
    }

    /// The C++ test, at an instance of record type `ty`, that the class
    /// serving it declares the reserved constructor (dependent_unset).
    fn has_unset_ctor(self, const ty: string) -> string {
        return "requires { " + Speller::_member_type(
            ty,
            true,
            LowerTargets::unset_ctor_tag(),
            "",
        ) + "; }"
    }

    /// The slots of field `f` in the class C++ picks for dependent record
    /// type `ty` (LowerTargets::memberwise_at), a comma before each but the
    /// first of `before`; with `whole` only the first slot, one value for all.
    priv fn _named_slots(self,
                         const ty:     string,
                         f:            *Declarations::FieldDecl,
                         const before: string,
                         whole:        bool) -> string {
        var n = if (whole) => (1 as u64) else => Speller::memberwise_slots(f)
        var at = Speller::_as_qualifier(
            ty,
        ) + "::" + LowerTargets::memberwise_own() + "::" + LowerTargets::memberwise_at(
            self.leaf(f),
            Speller::slot_shape(f),
        )

        var s = before.copy()
        for var j: u64 = 0; j < n; ++j {
            s += if (s.size() > 0) => (", ") else => ""
            s += at.copy()
            if j > 0 {
                s += f" + {j}"
            }
        }

        return s
    }

    /// Braces on dependent record type `ty` whose class differs per instance
    /// (braces_ask), up to the values, each after a comma, and `})`: the
    /// class that serves takes them in braces where it is an aggregate, else
    /// through its memberwise constructor by slot. The values stand outside
    /// the closure, so one that leaves the function or waits does it in the
    /// function that wrote it, and each is written once. `fs` are the fields
    /// given, in the order the values follow in; one with a text in `parts`
    /// is built from that text and has no value, and one with `whole` is an array
    /// that takes one value for all of its slots (LowerTargets::memberwise_elem):
    /// its text here is the same at any length.
    ///
    ///   [](auto&& s) -> P<T> {
    ///     if constexpr (__is_aggregate(P<T>)) { return P<T>{.a = <slot 0>, .b = <slot 1>}; }
    ///     else { return P<T>(::__kairo_named{::__kairo_fields<P<T>::__kairo_own::__kairo_at_a, P<T>::__kairo_own::__kairo_at_b>{}, <slot 0>, <slot 1>}); }
    ///   }(::__kairo_named{::__kairo_fields<0, 1>{}, v0, v1})
    fn asked_head(self,
                  const ty:    string,
                  const fs:    [*Declarations::FieldDecl],
                  const parts: [string],
                  const whole: [bool]) -> string {
        var nd = "::" + LowerTargets::memberwise_named() + "{::" + LowerTargets::memberwise_fields() + "<"
        var braces     = ""
        var slots      = ""
        var values     = ""
        var given      = ""
        var packs      = ""
        var seqs       = ""
        var made       = ""
        var k:     u64 = 0
        for var i: usize = 0; i < fs.size(); ++i {
            var leaf = self.leaf(fs[i])
            braces += (if (i == 0) => ("") else => ", ") + "." + leaf.copy() + " = "
            slots = self._named_slots(ty, fs[i], slots, whole[i])
            if parts[i].size() > 0 {
                braces += parts[i].copy()
                values += ", " + parts[i].copy()
                continue
            }

            var n = Speller::memberwise_slots(fs[i])
            for var j: u64 = 0; j < (if (whole[i]) => (1 as u64) else => n); ++j {
                given += (if (given.size() == 0) => ("") else => ", ") + f"{k + j}"
                values += ", ::" + LowerTargets::memberwise_slot() + f"<{k + j}, void>(" + LowerTargets::address_of(
                    "__kairo_s",
                ) + ")"
            }

            var *t? = if (fs[i]->type_ != &null) => (unwrap!(fs[i]->type_)->canonical) else => &null
            var of = "decltype(" + Speller::_as_qualifier(ty) + "::" + leaf + ")"
            if whole[i] {
                // A C++ unit's flags may ask for the braces of each inner array
                var flat = !self._cg->for_cxx
                var ix   = f"__kairo_i{k}"
                var sz   = LowerTargets::cxx_size_t()
                var sq   = "::" + LowerTargets::memberwise_seq()
                var len  = n
                var *a?  = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
                while !flat && a != &null {
                    len = a->size_bits as u64
                    a = dyn_cast_if_present<FixedArrayType>(
                        canon_unqual(a->element),
                    )
                }

                packs += (if (packs.size() == 0) => ("") else => ", ") + sz + "... " + ix
                seqs += (if (seqs.size() == 0) => ("")
                         else => ", ") + sq + "<" + sz + ", " + ix + "...>"
                made += (if (made.size() == 0) => ("")
                         else => ", ") + LowerTargets::make_index_seq() + "<" + sq + ", " + sz + f", {len}>" + "{}"
                var from: u64 = 0
                braces += Speller::_whole_part(
                    t,
                    Speller::_part_of(of, k),
                    ix,
                    flat,
                    &from,
                )

                k += n
                continue
            }

            braces += Speller::_asked_part(t, of, &k)
        }

        braces = ty.copy() + "{" + braces + "}"
        if packs.size() > 0 {
            braces = "[&]<" + packs + ">(" + seqs + ") -> " + ty.copy() + " { return " + braces + "; }(" + made + ")"
        }

        var s = "[]([[maybe_unused]] auto&& __kairo_s) -> " + ty.copy() + " { if constexpr (__is_aggregate(" + ty.copy() + ")) { return "
        s += braces + "; } else { return " + ty.copy() + "(" + nd.copy() + slots + ">{}" + values + "}); } }("
        return s + nd + given + ">{}"
    }

    /// The part of type `of` a field takes from slot `k` on in the braces of
    /// asked_head: braces over an array of `t`, a slot per leaf. A const field's
    /// part is the one its type has without const: the helper is chosen by type.
    priv static fn _asked_part(t: *Type?, const of: string, k: *u64) -> string {
        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(t))
        if a == &null {
            var p = Speller::_part_of(of, *k)
            *k += 1
            return "static_cast<typename " + p.copy() + "::type>(" + p + "::of(" + LowerTargets::address_of(
                "__kairo_s",
            ) + "))"
        }

        var s = "{"
        for var i: u64 = 0; i < (a->size_bits as u64); ++i {
            s += (if (i == 0) => ("") else => ", ") + Speller::_asked_part(
                a->element,
                of,
                k,
            )
        }

        return s + "}"
    }

    /// The memberwise_part of slot `k` for a field of type `of` in asked_head.
    priv static fn _part_of(const of: string, k: u64) -> string {
        return "::" + LowerTargets::memberwise_part() + f"<{k}, __remove_cv(" + of + "), __remove_cvref(decltype(__kairo_s))>"
    }

    /// The braces of array type `t` whose slots one value fills: `p` is the part of
    /// the first slot, and the pack `ix` counts the leaves, all of them with `flat`,
    /// else those of an innermost array; `from` are the leaves ahead of it.
    priv static fn _whole_part(t:        *Type?,
                               const p:  string,
                               const ix: string,
                               flat:     bool,
                               from:     *u64) -> string {
        var *a      = cast<FixedArrayType>(unwrap!(canon_unqual(t)))
        var *inner? = canon_unqual(a->element)
        if flat || !isa_and_present<FixedArrayType>(inner) {
            var at = if (*from == 0) => (ix.copy()) else => f"{*from} + " + ix
            *from += a->size_bits as u64
            return "{static_cast<typename " + p + "::type>(" + p + "::of(" + LowerTargets::address_of(
                "__kairo_s",
            ) + ", " + at + "))...}"
        }

        var s = "{"
        for var i: u64 = 0; i < (a->size_bits as u64); ++i {
            s += (if (i == 0) => ("") else => ", ") + Speller::_whole_part(
                inner,
                p,
                ix,
                flat,
                from,
            )
        }

        return s + "}"
    }

    /// What field `f` of record type `of` is built from when its type is a
    /// generic parameter whose argument keeps a part unset
    /// (DeclFacts::instance_unset_arg): the argument's value_init. "" for
    /// every other field: its own default builds it.
    fn unset_part(self, of: *Type?, f: *Declarations::FieldDecl?) -> string {
        var *a? = DeclFacts::instance_unset_arg(of, f)
        return if (a != &null) => (self.value_init(a)) else => ""
    }

    /// value_init of record type `c`, spelled `ty`, that keeps a part
    /// unset. The pattern's class has no default constructor when it
    /// leaves a field unset itself (DeclFacts::record_keeps_unset), and its
    /// reserved one builds it. A field whose argument keeps a part unset
    /// (unset_part) is not the pattern's to build, so then each such field
    /// is spelled out: through the memberwise constructor where the class
    /// has one, the marker in every other slot building it as the reserved
    /// one does; as designated braces for an aggregate, every other member
    /// from its own default.
    ///
    ///   R(typename R::__kairo_unset{})
    ///   Box<R>{.v = R(typename R::__kairo_unset{})}
    ///   Pair<R>(typename Pair<R>::__kairo_mw{}, R(...), typename Pair<R>::__kairo_mw{})
    ///
    /// A dependent type whose class differs per instance asks it (asked_head).
    priv fn _unset_build(self, c: *Type, const ty: string) -> string {
        var *layout? = Speller::checked_layout(
            cast<RecordType>(c),
            self._cg->instances,
        )

        var ask = Speller::braces_ask(c, self._cg->instances)
        var mwc = Speller::braces_call(layout)
        var mw = Speller::_member_type(
            ty,
            true,
            LowerTargets::memberwise_tag(),
            "",
        ) + "{}"
        var parts                             = ""
        var fs:    [*Declarations::FieldDecl]
        var texts: [string]
        var whole: [bool]
        var any                               = false
        var fields = DeclFacts::decl_stored_fields(layout)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            var p  = self.unset_part(c, f)
            any = any || p.size() > 0
            if ask {
                if p.size() > 0 {
                    fs.push(f)
                    texts.push(p.copy())
                    whole.push(false)
                }

                continue
            }

            if !mwc {
                if p.size() > 0 {
                    parts += if (parts.size() == 0) => ("") else => ", "
                    parts += "." + self.leaf(f) + " = " + p
                }

                continue
            }

            // an argument's field is a generic parameter, never an array:
            // one slot
            if p.size() > 0 {
                parts += ", " + p
                continue
            }

            for var j: u64 = 0; j < Speller::memberwise_slots(f); ++j {
                parts += ", " + mw.copy()
            }
        }

        if !any {
            return ty.copy() + "(" + Speller::_member_type(
                ty,
                true,
                LowerTargets::unset_ctor_tag(),
                "",
            ) + "{})"
        }

        if ask {
            return self.asked_head(ty, fs, texts, whole) + "})"
        }

        return if (mwc) => (ty.copy() + "(" + mw + parts + ")")
               else => ty.copy() + "{" + parts + "}"
    }

    /// The slice record `view` built over the storage of array `fa` that
    /// `storage` names: `view(&(storage)[0], N)`. C++ has no conversion from
    /// a C array to the record.
    fn array_view_over(self,
                       const view:    string,
                       const storage: string,
                       fa:            *FixedArrayType) -> string {
        // An element that is itself an array is viewed as its record
        // (`Slice<__kairo_arr<int, 2>>`), whose pointer a raw `int (*)[2]`
        // does not convert to.
        var *el?  = canon_unqual(fa->element->canonical)
        var first = Speller::address_of(fa->element, "(" + storage + ")[0]")
        if isa_and_present<FixedArrayType>(el) {
            first = "::" + LowerTargets::array_record_ptr() + "(" + first + ")"
        }

        return view.copy() + "(" + first + ", " + self.array_extent(fa) + ")"
    }

    /// The extent of a complete array `fa`: the number, or for `[T; N]` over
    /// a generic value parameter, the parameter.
    fn array_extent(self, fa: *FixedArrayType) -> string {
        if fa->extent_param != &null {
            return self._type(fa->extent_param)
        }

        return f"{fa->size_bits}"
    }

    /// `::__kairo_rtav<E>` (LowerTargets::rta_view) for runtime array `a`,
    /// `E const` with `konst`, behind `E` so that it qualifies a pointer
    /// element and not what it points at: a runtime-array parameter and
    /// every other position that names one without owning it.
    fn rta_view(self,
                a:     *FixedArrayType,
                konst: bool,
                subst: *InstanceEntry? = null,
                scope: *Decl? = null) -> string {
        var e = self.value_specifier(a->element, subst, scope)
        if konst {
            e += " const"
        }

        return "::" + LowerTargets::rta_view() + "<" + e + ">"
    }

    /// `t` as ONE type-specifier that text may follow, and as a template
    /// argument or a pointee: `_type`, except that a fixed array is its
    /// record, `::__kairo_arr<E, N>` (LowerTargets::array_record), its
    /// element spelled the same way and a qualifier on the element or the
    /// array hoisted onto the outermost record (`const [i32; 2]` and
    /// `[const i32; 2]` are one C++ type, `const __kairo_arr<int, 2>`, the
    /// form the preamble's `__kairo_arr_w` gives the raw type). Every
    /// spelling that appends `*`, `&`, ` const &` or a name to a type it got
    /// as a string goes through here: an extension's receiver, a witness's
    /// Self, a generic parameter an instance binds to an array, a pointer's
    /// pointee.
    fn type_specifier(self,
                      t:     *Type?,
                      subst: *InstanceEntry? = null,
                      scope: *Decl? = null) -> string {
        var *c? = if (t != &null && t->canonical != &null) => (t->canonical) else => t
        var q   = 0 as u8
        var rec = self._array_record(c, &q, subst, scope)
        if rec.size() == 0 {
            return self._type(t, subst, scope)
        }

        // an atomic element's class is the record's argument, not a qualifier
        return Speller::quals_prefix(q & ~QUAL_ATOMIC) + rec
    }

    /// The qualifiers of the complete fixed array `t` at every depth, its
    /// innermost element's included, or-ed: the one place they are written,
    /// outside the outermost array, is one C++ type with any other. 0 for
    /// anything else.
    pub static fn array_quals(t: *Type?) -> u8 {
        if t == &null || !Speller::is_array_record(t) {
            return 0
        }

        var q = 0 as u8
        var *u? = Speller::_strip_quals(
            if (t->canonical != &null) => (t->canonical) else => t,
            &q,
        )

        while Speller::is_array_record(u) {
            var *e = cast<FixedArrayType>(unwrap!(u))->element
            u = Speller::_strip_quals(
                if (e->canonical != &null) => (e->canonical) else => e,
                &q,
            )
        }

        return q
    }

    /// `c` under its qualifiers, which are or-ed into `q`.
    priv static fn _strip_quals(c: *Type?, @inout q: u8) -> *Type? {
        var *u? = c
        while u != &null && isa<QualifiedType>(u) {
            q = q | cast<QualifiedType>(u)->quals
            var *i? = cast<QualifiedType>(u)->inner
            u = if (i != &null && i->canonical != &null) => (i->canonical) else => i
        }

        return u
    }

    /// `t` under its qualifiers is a complete fixed array: the array record
    /// wherever type_specifier spells it.
    pub static fn is_array_record(t: *Type?) -> bool {
        var q   = 0 as u8
        var *c? = if (t != &null && t->canonical != &null) => (t->canonical) else => t
        var *a? = dyn_cast_if_present<FixedArrayType>(
            Speller::_strip_quals(c, &q),
        )

        return a != &null && !a->is_incomplete && !a->runtime_extent
    }

    /// `d` is a generic value parameter of a fixed array type: its template
    /// parameter is the array's record, whose member `v` is the array.
    pub static fn is_array_param(d: *Decl?) -> bool {
        var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(d)
        return gp != &null && gp->is_const_param && Speller::is_array_record(gp->value_type)
    }

    /// `c` as the array record with its qualifiers, at any depth of the
    /// array, or-ed into `q`, or "" when `c` is no complete fixed array.
    priv fn _array_record(self,
                          c:        *Type?,
                          @inout q: u8,
                          subst:    *InstanceEntry?,
                          scope:    *Decl?) -> string {
        if !Speller::is_array_record(c) {
            return ""
        }

        var *a = cast<FixedArrayType>(unwrap!(Speller::_strip_quals(c, &q)))

        var *e? = if (a->element->canonical != &null) => (a->element->canonical) else => a->element
        var es  = self._array_record(e, &q, subst, scope)
        if es.size() == 0 {
            var eq   = 0 as u8
            var *eu? = Speller::_strip_quals(e, &eq)
            q = q | eq
            es = if ((eq & QUAL_ATOMIC) != 0) => (self._atomic_class(
                     eu,
                     subst,
                     scope,
                 ))
                 else => self._type(eu, subst, scope)
        }

        var ext = if (a->extent_param != &null) => (self._type(
                      a->extent_param,
                      subst,
                      scope,
                  ))
                  else => f"{a->size_bits}"
        var rec = "::" + LowerTargets::array_record() + "<" + es + ", " + ext + ">"
        if !zst_array_form(a) {
            return rec
        }

        return self._zst_array(a, es, ext, rec)
    }

    /// `t` is spelled with a zero-sized array helper (zst_array_form).
    pub static fn zst_array_spelled(t: *Type?) -> bool {
        return zst_array_form(t)
    }

    /// `e`, an array's element, is a bare type parameter: an instance may
    /// bind it to an array.
    priv static fn _open_elem(e: *Type?) -> bool {
        var q   = 0 as u8
        var *c? = if (e != &null && e->canonical != &null) => (e->canonical) else => e
        var *g? = dyn_cast_if_present<GenericParamType>(
            Speller::_strip_quals(c, &q),
        )

        return g != &null && !g->is_pack
    }

    /// `t` is a parameter's array in zst_array_form whose element is open: its
    /// raw form goes through the array record's `_raw` (_raw_elem), so the
    /// preamble defines the array record.
    pub static fn array_param_open(t: *Type?) -> bool {
        var *a? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(
                if (t != &null && t->canonical != &null) => (t->canonical) else => t,
            ),
        )

        return a != &null && zst_array_form(a) && Speller::_open_elem(a->element)
    }

    /// An open element (_open_elem) as the raw array holds it:
    /// `typename ::__kairo_arr_raw<E>::t`, E itself unless the instance binds
    /// it to an array, then that array raw (`[i32; 2]` is `int[2]`), the form
    /// of the argument a caller passes for `[E; N]`.
    priv fn _raw_elem(self, e: *Type?, subst: *InstanceEntry?, scope: *Decl?) -> string {
        var q   = 0 as u8
        var *c? = if (e != &null && e->canonical != &null) => (e->canonical) else => e
        var s = "typename ::" + LowerTargets::array_record_raw() + "<" + self._type(
            Speller::_strip_quals(c, &q),
            subst,
            scope,
        ) + ">::t"

        return Speller::quals_prefix(q) + s
    }

    /// `a` in zst_array_form, its element spelled `es`, its extent `ext`,
    /// `raw` the array as C++ holds it otherwise. Known zero-sized (`[T; 0]`
    /// or a zero-sized element): the `__kairo_zarray<E, N>` class itself,
    /// with no array record to define, a void element being the unit, which
    /// a class can hold. Else `__kairo_za<E, N, raw>`, the zarray where the
    /// instance's E is zero-sized and `raw` everywhere else.
    priv fn _zst_array(self,
                       a:         *FixedArrayType,
                       const es:  string,
                       const ext: string,
                       const raw: string) -> string {
        if (a->extent_param == &null && a->size_bits == 0)
            || zst_verdict(a->element) == ZstVerdict::Yes {
            var e = es.copy()
            var *c? = canon_unqual(
                if (a->element->canonical != &null) => (a->element->canonical) else => a->element,
            )

            var *eb? = dyn_cast_if_present<BuiltinType>(c)
            if eb != &null && eb->builtin == BuiltinKind::Void {
                e = "::" + LowerTargets::unit_type()
            }

            return "::" + LowerTargets::zst_array_class() + "<" + e + ", " + ext + ">"
        }

        return "::" + LowerTargets::zst_array() + "<" + es + ", " + ext + ", " + raw + ">"
    }

    /// The C++ spelling of an unresolved member type of a generic parameter
    /// (`T::Guard`, `T::A::B`) or of a template-id over one
    /// (`traits<T>::size_type`) as `typename T::Guard`, or "" for any other
    /// type: a type unresolved for any other reason is still a Sema gate
    /// failure, and must keep ICEing.
    fn dependent_member(self, t: *Type?) -> string {
        if t == &null || t->kind != TypeKind::ChainType {
            return ""
        }

        var *ch = cast<ChainType>(t)
        if ch->segments.size() < 2 {
            return ""
        }

        var *s0 = ch->segments.get(0)
        var out = ""
        if s0->resolved_type != &null
            && unwrap!(s0->resolved_type)->canonical != &null
            && isa_and_present<GenericParamType>(unwrap!(s0->resolved_type)->canonical) {
            out = "typename " + self._type(s0->resolved_type)
        } else if s0->resolved_decl != &null
            && isa_and_present<Declarations::GenericParamDecl>(
                s0->resolved_decl,
            )
            && !is_null_addr(s0->name) {
            out = "typename " + *TokenText::from_range(
                s0->name->range,
                self._cg->ctx->sm,
            ).get_text()
        } else if s0->generic_args.size() > 0
            && s0->resolved_type != &null
            && unwrap!(s0->resolved_type)->canonical != &null
            && unwrap!(unwrap!(s0->resolved_type)->canonical)->is_dependent() {
            // `traits<T>::size_type`: a member of a template-id whose
            // arguments name a generic parameter, as dependent as `T::X`.
            out = "typename " + self._type(s0->resolved_type)
        } else if s0->resolved_decl != &null && s0->generic_args.size() > 0 {
            var args = ""
            var dep  = false
            for var i: usize = 0; i < s0->generic_args.size(); ++i {
                var *a = s0->generic_args.get(i)->ty
                if is_null_addr(a) || a->canonical == &null {
                    return ""
                }

                dep = dep || unwrap!(a->canonical)->is_dependent()
                if i > 0 {
                    args += ", "
                }

                args += self._type(a)
            }

            if !dep {
                return ""
            }

            out = "typename " + self.qual_name(s0->resolved_decl) + "<" + args + ">"
        } else {
            return ""
        }

        for var i: usize = 1; i < ch->segments.size(); ++i {
            var *sg = ch->segments.get(i)
            if is_null_addr(sg->name) || sg->generic_args.size() > 0 {
                return ""
            }

            out += "::" + *TokenText::from_range(
                sg->name->range,
                self._cg->ctx->sm,
            ).get_text()
        }

        return out
    }

    /// `type name` with the declarator folded in: `int x`, `int (*f)(int)`.
    /// Empty `name` gives the abstract form. `scope` as for _type.
    /// `raw_elem`: `t_in` is a parameter's array, which the caller's raw array
    /// binds (array_param_open).
    fn decl(self,
            t_in:       *Type?,
            const name: string,
            subst:      *InstanceEntry? = null,
            scope:      *Decl? = null,
            raw_elem:   bool = false) -> string {
        if t_in == &null {
            return self._join("void", name)
        }

        var *t? = t_in->canonical
        if t == &null {
            // `T::Guard` under a duck `<T: type>`: no canonical until an
            // instance names T, so C++ resolves it (`typename T::Guard`).
            var dm = self.dependent_member(t_in)
            if dm.size() > 0 {
                return self._join(dm.copy(), name)
            }

            self._ice(
                t_in->range,
                "CXXSpell: type with no canonical reached codegen (sema gate failure)",
            )
        }

        match unwrap!(t)->kind {
            case TypeKind::QualifiedType {
                if canon_has_atomic(t) {
                    return self._join(self._atomic_type(t, subst, scope), name)
                }

                var *q  = cast<QualifiedType>(unwrap!(t))
                var pfx = ""
                if (q->quals & QUAL_CONST) != 0 {
                    pfx += "const "
                }

                if (q->quals & QUAL_VOLATILE) != 0 {
                    pfx += "volatile "
                }

                // A qualifier on a pointer belongs to the pointer, after the
                // `*` (`S *const &`); a prefix would make it the pointee's
                // (`const S *&`), a reference clang refuses to bind to a
                // `S *` element (vector<S *>::push_back's `const value_type&`).
                // Same for an opaque: its text is a whole C++ type, and a
                // prefix on `int ::S::*` qualifies the int, not the member
                // pointer.
                var *ic? = unwrap!(q->inner)->canonical
                if ic != &null
                    && (ic->kind == TypeKind::PointerType || ic->kind == TypeKind::OpaqueFFIType) {
                    var after = ""
                    if (q->quals & QUAL_CONST) != 0 {
                        after += "const"
                    }

                    if (q->quals & QUAL_VOLATILE) != 0 {
                        after += if (after.size() > 0) => (" volatile") else => "volatile"
                    }

                    return self.decl(
                        q->inner,
                        if (name.size() > 0) => (after + " " + name) else => after,
                        subst,
                        scope,
                    )
                }

                // `const T` under an instance that binds T to a const type
                // is that type: the qualifier folds, as it does in the
                // template, and is spelled once.
                if q->quals == QUAL_CONST && self._subst_is_const(q->inner, subst) {
                    return self.decl(q->inner, name, subst, scope)
                }

                // East const on a type parameter under an instance: the
                // instance spells T as text (`X *`), and a prefix would then
                // qualify X (`const X **`) where `*const T` means
                // `X *const *`. A template body keeps the prefix.
                if ic != &null
                    && subst != &null
                    && pfx.size() > 0
                    && ic->kind == TypeKind::GenericParamType
                    && !cast<GenericParamType>(ic)->is_pack {
                    var after = if ((q->quals & QUAL_CONST) != 0) => ("const") else => ""
                    if (q->quals & QUAL_VOLATILE) != 0 {
                        after += if (after.size() > 0) => (" volatile") else => "volatile"
                    }

                    return self.decl(
                        q->inner,
                        if (name.size() > 0) => (after + " " + name) else => after,
                        subst,
                        scope,
                    )
                }

                return pfx + self.decl(q->inner, name, subst, scope)
            } case TypeKind::LaneVectorType {
                var *lv = cast<LaneVectorType>(unwrap!(t))
                if self.inline_lanes && !lv->is_mask {
                    return self._join(
                        builtin_info(
                            lv->lane,
                        )->cxx.copy() + f" __attribute__((vector_size({lv->width_bits() / 8})))",
                        name,
                    )
                }

                return self._join(Speller::lane_spelling(lv, false), name)
            } case TypeKind::LaneQueryType {
                // The instance's answer, from the preamble's lane query.
                var *q = cast<LaneQueryType>(unwrap!(t))
                var w  = if (q->is_mask) => ("mask") else => "lane"
                return self._join(
                    "typename ::" + LowerTargets::lane_helper(
                        "ql",
                    ) + "<__remove_cvref(" + self.decl(
                        q->base,
                        "",
                        subst,
                        scope,
                    ) + ")>::" + w,
                    name,
                )
            } case TypeKind::BuiltinType {
                var *b = cast<BuiltinType>(unwrap!(t))
                if b->builtin == BuiltinKind::Never {
                    return self._join("void", name)
                }

                if self.fold_sizes {
                    var fk = self.size_fold(b->builtin)
                    if fk != b->builtin {
                        self.sizes_folded += 1
                        return self._join(builtin_info(fk)->cxx.copy(), name)
                    }
                }

                return self._join(b->cxx_emission(), name)
            } case TypeKind::RecordType {
                if self.auto_hidden && self.names_hidden_member(t) {
                    return self._join("auto", name)
                }

                return self._join(
                    self._record(cast<RecordType>(unwrap!(t)), subst, scope),
                    name,
                )
            } case TypeKind::PointerType {
                // An `unsafe *T` to an arithmetic T reads and writes as
                // may_alias (LowerTargets::may_alias): type punning through
                // raw pointers is defined, so TBAA must not reorder it.
                var *ma? = Speller::may_alias_pointee(
                    cast<PointerType>(unwrap!(t)),
                )

                if ma != &null && !is_null_addr(self._cg) && self._cg->may_alias {
                    var pq = Speller::quals_prefix(
                        canon_quals(cast<PointerType>(unwrap!(t))->pointee->canonical),
                    )

                    return self._join(
                        pq + "typename ::" + LowerTargets::may_alias() + "<" + self.decl(
                            ma,
                            "",
                            subst,
                            scope,
                        ) + ">::t",
                        "*" + name,
                    )
                }

                // `*T` where `void` is not T's spelling (void_form_param)
                var *vc? = cast<PointerType>(unwrap!(t))->pointee->canonical
                var *vg? = dyn_cast_if_present<GenericParamType>(
                    canon_unqual(vc),
                )

                if vg != &null {
                    var vp = self.void_form_param(unwrap!(vg), canon_quals(vc), subst)
                    if vp.size() > 0 {
                        return self._join(vp, "*" + name)
                    }
                }

                // A pointer to an array points at its record: the one
                // spelling of `*[T; N]` as a template argument
                // (`[*[i32; 2]]`) and anywhere else, so `&a` converts at
                // the address-of (EmitIR::_unary) and nowhere later.
                var *pe = cast<PointerType>(unwrap!(t))->pointee
                if pe->canonical != &null
                    && isa_and_present<FixedArrayType>(
                        canon_unqual(pe->canonical),
                    ) {
                    return self._join(
                        self.type_specifier(pe, subst, scope),
                        "*" + name,
                    )
                }

                return self.decl(pe, "*" + name, subst, scope)
            } case TypeKind::CXXLValueRefType {
                // no reference to C++'s void: a void value is the unit class
                return self.value_decl(
                    cast<CXXLValueRefType>(unwrap!(t))->referee,
                    "&" + name,
                    subst,
                    scope,
                )
            } case TypeKind::CXXRValueRefType {
                return self.value_decl(
                    cast<CXXRValueRefType>(unwrap!(t))->referee,
                    "&&" + name,
                    subst,
                    scope,
                )
            } case TypeKind::FixedArrayType {
                var *a = cast<FixedArrayType>(unwrap!(t))
                // a runtime array anywhere but its own declaration is its
                // view, pointer and length (EmitIR::_rta_local owns one)
                if runtime_array_of(a) != &null {
                    return self._join(
                        self.rta_view(a, false, subst, scope),
                        name,
                    )
                }

                var ext = ""
                if !a->is_incomplete {
                    ext = f"{a->size_bits}"
                }

                // `[T; N]` for a generic value parameter: the parameter, or
                // its instance's value (Compiler/Spec/Eval.md#generic-value-parameters).
                if a->extent_param != &null {
                    ext = self._type(a->extent_param, subst, scope)
                }

                // `[]` binds tighter than `*` and `&`: a pointer or reference
                // TO an array parenthesizes its declarator.
                var nm = name.copy()
                if nm.size() > 0 && (nm.data()[0] == ('*' as u8) || nm.data()[0] == ('&' as u8)) {
                    nm = "(" + nm + ")"
                }

                // an element that may be zero-sized: `__kairo_za`, the
                // `__kairo_zarray` class where it is (zst_array_form)
                if zst_array_form(a) {
                    var raw = self.decl(a->element, f"[{ext}]", subst, scope)
                    if raw_elem && Speller::_open_elem(a->element) {
                        raw = self._raw_elem(a->element, subst, scope) + f"[{ext}]"
                    }

                    return self._zst_array(
                        a,
                        self._type(a->element, subst, scope),
                        ext,
                        raw,
                    ) + " " + name
                }

                return self.decl(a->element, f"{nm}[{ext}]", subst, scope)
            }

            // A Kairo `fn(A) -> R` holds a capturing closure as well as a
            // function (closures.md: "no separate closure type"), so it is
            // the `::__kairo_fn<R(A...)>` value type, never a raw pointer:
            // a lambda with captures has no `R(*)(A...)`. It converts from a
            // function and back to one (for a C callee) on its own. Only a C
            // no-prototype pointer stays raw: no Kairo value has that type.
            case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(unwrap!(t))
                if f->is_unprototyped {
                    return self.decl(
                        f->return_type,
                        f"(*{name})()",
                        subst,
                        scope,
                    )
                }

                // `unsafe fn(A) -> R` is the plain `R(*)(A)`: one word,
                // called directly, what a C callee or field holds.
                // `noexcept` only when written `@unwind(never)`: it is part
                // of the type and of every mangled name holding it, and a C++
                // caller's ordinary function or an imported pointer converts
                // to no `noexcept` one, least of all inside another type
                // (`Null<...>`, `handler**`).
                if f->is_raw {
                    return self._join(
                        self.raw_fn_type(
                            f,
                            if (f->is_noexcept) => (" noexcept") else => "",
                            subst,
                            scope,
                        ),
                        name,
                    )
                }

                return self._join(
                    "::" + LowerTargets::fn_value() + "<" + self.fn_signature(
                        f,
                        subst,
                        scope,
                    ) + ">",
                    name,
                )
            } case TypeKind::GenericParamType {
                var pe = self.pack_elem(t)
                if pe.size() > 0 {
                    return self._join(pe, name)
                }

                return self._join(
                    self._gparam(cast<GenericParamType>(unwrap!(t)), subst),
                    name,
                )
            }

            // `T::Node` is the witness's member type: `typename
            // ::ns::Graph_witness<T>::Node`. One template body, every
            // instance: each conformance's specialization declares it
            // (EmitWitness), so C++ selects the type per instance (Compiler/Spec/Generics.md
            // D2). Inside a witness, a base that is the interface's Self is
            // spelled as Self is there. `typename` always: it is allowed on
            // a qualified name that is not dependent.
            case TypeKind::AssocType {
                return self._join(
                    self.assoc_spelling(cast<AssocType>(unwrap!(t)), subst, scope),
                    name,
                )
            }

            // A generic VALUE argument (`4` of `Buf<4>`): the integer.
            case TypeKind::TypeExpr {
                var *v = cast<TypeExpr>(unwrap!(t))
                if !v->is_value {
                    self._ice(
                        t_in->range,
                        "CXXSpell: an unfolded generic value argument reached codegen; TypeResolve folds every one",
                    )

                    return ""
                }

                return self._join(self.value(v, subst, scope), name)
            } case TypeKind::OpaqueFFIType {
                var *o = cast<OpaqueFFIType>(unwrap!(t))
                return self._join(o->text(), name)
            }

            // `T?` is spelled as the record NullableTypeLowering gave it; with
            // none, that pass never saw this canonical.
            case TypeKind::NullableType {
                var *lw? = cast<NullableType>(unwrap!(t))->lowered
                if lw == &null {
                    self._ice(
                        t_in->range,
                        "CXXSpell: T? reached codegen with no lowered record; NullableTypeLowering must run first",
                    )

                    return ""
                }

                return self.decl(lw, name, subst, scope)
            } case TypeKind::TupleType {
                self._ice(
                    t_in->range,
                    "CXXSpell: TupleType canonical reached codegen; TypeResolve canonicalizes every tuple to its TupleN record",
                )

                return ""
            } default {
                self._ice(
                    t_in->range,
                    f"CXXSpell: {to_string(unwrap!(t)->kind)} is not a canonical kind",
                )

                return ""
            }
        }
    }

    /// The elements of a list (ValueOp::List) in the braces of its type. A lane
    /// vector or mask is spelled as LaneEmit spells a list literal of one: a
    /// mask stores -1 and 0. An array is its record (type_specifier), and plain
    /// braces `inside` another list: the field or element it fills is one.
    priv fn _list_value(self,
                        v:      *TypeExpr,
                        subst:  *InstanceEntry?,
                        scope:  *Decl?,
                        inside: bool = false) -> string {
        var *t? = canon_unqual(v->vty)
        if isa_and_present<RecordType>(t) {
            return self._record_value(v, cast<RecordType>(unwrap!(t)), subst, scope)
        }

        var *lv? = dyn_cast_if_present<LaneVectorType>(t)
        var mask = lv != &null && lv->is_mask
        var s    = ""
        for var i: usize = 0; i < v->vops.size(); ++i {
            if i > 0 {
                s += ", "
            }

            var e = self._list_part(v->vops[i], subst, scope)
            if lv == &null {
                s += e
                continue
            }

            var lane = builtin_info(lv->lane)->cxx.copy()
            s += if mask => f"static_cast<{lane}>(({e}) ? -1 : 0)"
                 else => f"static_cast<{lane}>({e})"
        }

        s = "{" + s + "}"
        if lv != &null {
            if mask {
                s = "{" + Speller::lane_spelling(unwrap!(lv), true) + s + "}"
            }

            return Speller::lane_spelling(unwrap!(lv), false) + s
        }

        if !inside && Speller::is_array_record(t) {
            return self.type_specifier(t, subst, scope) + "{" + s + "}"
        }

        return s
    }

    /// Value `o` in the braces of a list.
    priv fn _list_part(self, o: *Type, subst: *InstanceEntry?, scope: *Decl?) -> string {
        var *l? = dyn_cast<TypeExpr>(o)
        if l != &null && l->is_value && l->vop == ValueOp::List {
            return self._list_value(unwrap!(l), subst, scope, true)
        }

        return self._operand(o, subst, scope)
    }

    /// `v`, a value of struct, tuple or class `t` with a value per base and field in
    /// declaration order, in the order the class stores its fields. Through
    /// the memberwise constructor where the class declares one, as EmitIR::
    /// _init: it takes an array leaf by leaf, or as one value where its length
    /// is a value parameter's.
    priv fn _record_value(self,
                          v:     *TypeExpr,
                          t:     *RecordType,
                          subst: *InstanceEntry?,
                          scope: *Decl?) -> string {
        var *layout? = Speller::layout_of(t->decl, self._cg->instances)
        var fields   = DeclFacts::decl_fields(layout)
        var stored   = DeclFacts::decl_stored_fields(layout)
        var ty       = self._type(t, subst, scope)
        var built = self.declares_ctor(layout) || DeclFacts::record_keeps_unset(layout)
        var s = if (built) => ("typename " + ty + "::" + LowerTargets::memberwise_tag() + "{}")
                else => ""
        var own: usize = 0
        for var i: usize = 0; i < fields.size(); ++i {
            if !is_null_addr(fields[i]) && !fields[i]->is_static() && !fields[i]->is_eval() {
                own += 1
            }
        }

        // a class's bases lead
        var bases = if (v->vops.size() > own) => (v->vops.size() - own) else => 0
        for var i: usize = 0; i < bases; ++i {
            s += (if (s.size() > 0) => (", ") else => "") + self._list_part(
                v->vops[i],
                subst,
                scope,
            )
        }

        for var i: usize = 0; i < stored.size(); ++i {
            var at       = bases
            var f: usize = 0
            while f < fields.size() && fields[f] != stored[i] {
                if !is_null_addr(fields[f]) && !fields[f]->is_static() && !fields[f]->is_eval() {
                    at += 1
                }

                f += 1
            }

            if is_null_addr(stored[i])
                || stored[i]->is_static()
                || stored[i]->is_eval()
                || f == fields.size()
                || at >= v->vops.size()
                || built && Speller::memberwise_slots(stored[i]) == 0 {
                continue
            }

            if s.size() > 0 {
                s += ", "
            }

            if !built {
                s += self._list_part(v->vops[at], subst, scope)
                continue
            }

            // the pattern's type: a `T` that is an array is one value
            var *ft?            = canon_unqual(unwrap!(stored[i]->type_)->canonical)
            var parts: [string]
            self._leaves(v->vops[at], ft, subst, scope, &parts)
            var text = ""
            for var j: usize = 0; j < parts.size(); ++j {
                text += (if (j > 0) => (", ") else => "") + parts[j]
            }

            if !Speller::param_array_field(stored[i]) {
                s += text
            } else if parts.size() == 0 {
                s += "typename " + ty + "::" + LowerTargets::memberwise_zero() + "{}"
            } else {
                // the element's type, as deep in the value's as the field's
                var *l? = dyn_cast<TypeExpr>(v->vops[at])
                var *e? = if (l != &null) => (canon_unqual(l->vty)) else => &null
                while isa_and_present<FixedArrayType>(ft) && isa_and_present<FixedArrayType>(e) {
                    e  = canon_unqual(cast<FixedArrayType>(unwrap!(e))->element)
                    ft = canon_unqual(cast<FixedArrayType>(unwrap!(ft))->element)
                }

                s += "typename " + ty + "::template " + LowerTargets::memberwise_elems() + "<" + self.type_specifier(
                    e,
                    subst,
                    scope,
                ) + f", {parts.size()}>" + "{{" + text + "}}"
            }
        }

        return ty + "{" + s + "}"
    }

    /// Adds to `out` the values value `o` of a field declared `ft` is built
    /// from: an array's elements row by row, as deep as `ft` is one, else `o`.
    /// An array that is a `T`'s is whole, its record.
    priv fn _leaves(self,
                    o:     *Type,
                    ft:    *Type?,
                    subst: *InstanceEntry?,
                    scope: *Decl?,
                    out:   *[string]) {
        var *l?  = dyn_cast<TypeExpr>(o)
        var list = l != &null && l->is_value && l->vop == ValueOp::List
        var *a?  = dyn_cast_if_present<FixedArrayType>(ft)
        if l == &null || !list || a == &null {
            out->push(
                if list => self._list_value(unwrap!(l), subst, scope)
                else => self._operand(o, subst, scope),
            )

            return
        }

        for var i: usize = 0; i < l->vops.size(); ++i {
            self._leaves(
                l->vops[i],
                canon_unqual(a->element),
                subst,
                scope,
                &*out,
            )
        }
    }

    /// Value `o` read by the expression around it, where an array's record
    /// stands for the array in it.
    priv fn _operand(self, o: *Type, subst: *InstanceEntry?, scope: *Decl?) -> string {
        var s   = self._type(o, subst, scope)
        var *g? = dyn_cast<GenericParamType>(o)
        var *l? = dyn_cast<TypeExpr>(o)
        var arr = l != &null
            && l->is_value
            && l->vop == ValueOp::List
            && Speller::is_array_record(l->vty)
        if g != &null {
            var gps = DeclFacts::decl_generic_params(g->owner)
            arr = (g->param_index as usize) < gps.size()
                && Speller::is_array_param(gps[g->param_index as usize])
        }

        return if (arr) => (s + ".v") else => s
    }

    /// An operator node as C++. Integer arithmetic wraps at the node's type, but
    /// a C++ constant expression refuses a signed overflow, and `int` is what a
    /// narrower type computes in: it goes through the unsigned carrier, as in a
    /// body (wrap_carrier), and back. Float arithmetic goes through fop, which
    /// gives a zero divisor and a NaN as run time does; `-x` is `-0.0 - x`
    /// there, so a NaN is the one quiet NaN Sema folds and names the same
    /// instance.
    /// shortcut: at a type parameter's type only the way back is written, a
    /// signed overflow, a zero divisor or a NaN is the backend's error; use
    /// __make_unsigned and fop when it matters
    priv fn _operator_value(self, v: *TypeExpr, subst: *InstanceEntry?, scope: *Decl?) -> string {
        var k = v->vtok
        var l = self._type(v->vops[0], subst, scope)
        var r = if (v->vop == ValueOp::Unary) => "" else => self._type(v->vops[1], subst, scope)
        if Speller::ieee_float(v->vty) {
            var to = "static_cast<" + self._type(v->vty, subst, scope) + ">("
            var fop = "::" + LowerTargets::lane_helper("fop") + f"<{Speller::eval_op(k)}>(" + to
            return if (v->vop == ValueOp::Unary) => (fop + "-0.0), " + to + l + "))")
                   else => fop + l + "), " + to + r + "))"
        }

        var *bt? = dyn_cast_if_present<BuiltinType>(canon_unqual(v->vty))
        var back = v->vty != &null && (bt == &null || Speller::int_width(bt) < 32)
        if bt != &null
            && (bt->info()->is_signed() || back)
            && (k == TokenKind::OpPlus
                || k == TokenKind::OpMinus
                || k == TokenKind::OpStar
                || k == TokenKind::OpLessLess) {
            var to = self.wrap_carrier(bt)
            l = f"static_cast<{to}>({l})"
            if !r.is_empty() && k != TokenKind::OpLessLess {
                r = f"static_cast<{to}>({r})"
            }

            back = true
        }

        var sym = OperatorFacts::cxx_symbol(k)
        var s = if (v->vop == ValueOp::Unary) => ("(" + sym + l + ")")
                else => "(" + l + " " + sym + " " + r + ")"
        return if (back) => ("static_cast<" + self._type(v->vty, subst, scope) + ">" + s) else => s
    }

    /// A canonical value (Compiler/Spec/Eval.md#value-nodes, 3) as the C++ expression that
    /// computes it: the integer, or the expression Sema kept (`(N + 1)`,
    /// `::m::f(3)`, `::m::K`), each operand spelled as a type argument is
    /// (a value parameter, or its instance's value under `subst`). Every
    /// operator application is parenthesized, so the text means the same as
    /// an array bound and as a template argument, where a bare `>>` would
    /// close the list.
    fn value(self, v: *TypeExpr, subst: *InstanceEntry? = null, scope: *Decl? = null) -> string {
        if v->is_exact() {
            // C++ reads the digits of i64's minimum as a positive number,
            // which no signed type of 64 bits holds
            if v->vneg && v->vmag == (1 as u64) << 63 {
                return f"(-{v->vmag - 1} - 1)"
            }

            return if (v->vneg) => (f"-{v->vmag}") else => f"{v->vmag}"
        }

        match v->vop {
            case ValueOp::Decl {
                // An `eval for` binding is a local with no scope home: its
                // name, read from the table of the file it is written in.
                var *vd? = dyn_cast_if_present<Declarations::VariableDecl>(
                    v->vdecl,
                )

                if vd != &null && Speller::is_body_local(v->vdecl) {
                    return self.tok_name(
                        vd->name,
                        self._cg->ctx->sm->get_fid(vd->name.range),
                    )
                }

                // A static member named through a generic record's
                // instance (`Box<i64>::K`): the decl alone is the pattern's.
                if v->vty != &null {
                    return self.qualifier(v->vty, subst, scope) + "::" + self.leaf(
                        v->vdecl,
                    )
                }

                return self.qual_name(v->vdecl)
            } case ValueOp::Call {
                // An eval class's constructor (Compiler/Spec/Eval.md#eval-classes) is named by its
                // class; with no arguments, braced, or `X()` reads as a type.
                // A generic one's instance is vty; a static call through a
                // generic record's instance is named through vty, as the
                // member's decl alone names the class template.
                var isrec = isa_and_present<Declarations::ClassDecl>(v->vdecl)
                    || isa_and_present<Declarations::StructDecl>(v->vdecl)
                var nexp = v->vmag as usize
                var s    = ""
                if v->vty == &null {
                    s = self.qual_name(v->vdecl)
                } else if isrec {
                    s = self._type(v->vty, subst, scope)
                } else {
                    s = self.qualifier(v->vty, subst, scope) + "::"
                    if nexp > 0 && unwrap!(v->vty)->is_dependent() {
                        s += "template "
                    }

                    s += self.leaf(v->vdecl)
                }

                if isrec && v->vops.size() == 0 {
                    return s + "{}"
                }

                // The explicit generic arguments lead vops (vmag of them).
                if nexp > 0 {
                    s += "<"
                    for var i: usize = 0; i < nexp; ++i {
                        if i > 0 {
                            s += ", "
                        }

                        s += self._type(v->vops[i], subst, scope)
                    }

                    s += ">"
                }

                s += "("
                for var i: usize = nexp; i < v->vops.size(); ++i {
                    if i > nexp {
                        s += ", "
                    }

                    s += self._operand(v->vops[i], subst, scope)
                }

                return s + ")"
            } case ValueOp::Unary, ValueOp::Binary {
                return self._operator_value(v, subst, scope)
            } case ValueOp::Cast {
                // An implicit one (ValueSlot::_later) refuses a narrowing. A
                // list nothing typed yet brings its own braces.
                if v->vtok == TokenKind::OpLBrace {
                    var to   = self.type_specifier(v->vty, subst, scope)
                    var *l?  = dyn_cast<TypeExpr>(v->vops[0])
                    var from = self._type(v->vops[0], subst, scope)
                    var list = l != &null
                        && l->is_value
                        && l->vop == ValueOp::List
                        && l->vty == &null
                    return if (list) => (to + from) else => to + "{" + from + "}"
                }

                return "static_cast<" + self._type(v->vty, subst, scope) + ">(" + self._type(
                    v->vops[0],
                    subst,
                    scope,
                ) + ")"
            } case ValueOp::LaneCount {
                return "::" + LowerTargets::lane_helper("q") + "<__remove_cvref(" + self._type(
                    v->vops[0],
                    subst,
                    scope,
                ) + ")>::n"
            } case ValueOp::List {
                return self._list_value(v, subst, scope)
            } case ValueOp::Member {
                return "(" + self._type(v->vops[0], subst, scope) + ")." + self.leaf(
                    v->vdecl,
                )
            } case ValueOp::SizeOf {
                return "(::" + LowerTargets::kairo_sizeof() + "<" + self._type(
                    v->vops[0],
                    subst,
                    scope,
                ) + ">)"
            } case ValueOp::AlignOf {
                return "(::" + LowerTargets::kairo_alignof() + "<" + self._type(
                    v->vops[0],
                    subst,
                    scope,
                ) + ">)"
            } case ValueOp::Element {
                return "(" + self._operand(v->vops[0], subst, scope) + "[" + self._type(
                    v->vops[1],
                    subst,
                    scope,
                ) + "])"
            } case ValueOp::Float {
                // A literal nothing typed is C++'s double, as it is an f64.
                var *bt? = dyn_cast_if_present<BuiltinType>(
                    canon_unqual(v->vty),
                )

                return PrimitiveLimits::number_cxx(
                    if (bt != &null) => (bt->builtin) else => BuiltinKind::F64,
                    v->text(),
                )
            } case ValueOp::Str {
                // The literal constructor over the bytes, as a compile-time
                // literal is built in a body (Compiler/Spec/Eval.md#strings-at-compile-time): `__kairo_estr<...>`
                // or, past the inline limit, the named array EmitPlan
                // collected (note_eval_str). One object per content, so two
                // spellings of one value are template-argument-equivalent.
                var n    = (v->vmag as usize)
                var data = ""
                var two = !is_null_addr(self._cg)
                    && self._cg->tu != &null
                    && !is_null_addr(unwrap!(self._cg->tu)->global_scope)
                    && unwrap!(self._cg->tu)->global_scope->well_known()->two_word()
                if two {
                    data = "::" + LowerTargets::lit_str(
                        LowerTargets::eval_str_hash(v->vbytes, n),
                        n,
                    ) + "." + LowerTargets::lit_str_bytes()
                } else if n > LowerTargets::eval_str_inline_max() {
                    data = "::" + LowerTargets::eval_str_hashed(
                        LowerTargets::eval_str_hash(v->vbytes, n),
                        n,
                    )
                } else {
                    data = "::" + LowerTargets::eval_str() + "<"
                    for var i: usize = 0; i < n; ++i {
                        if i > 0 {
                            data += ", "
                        }

                        data += f"{(v->vbytes[i] as u32)}"
                    }

                    data += ">"
                }

                var cp: usize = 0
                for var i: usize = 0; i < n; ++i {
                    if (v->vbytes[i] & (0xC0 as u8)) != (0x80 as u8) {
                        cp += 1
                    }
                }

                return self._type(
                    v->vty,
                    subst,
                    scope,
                ) + "(" + data + ", " + f"{n}" + ", " + f"{cp}" + ")"
            } default {
                return ""
            }
        }
    }

    /// `::__kairo_lv<float, 16>`, `::__kairo_lm<signed int, 16>`; `inner`:
    /// a mask's stored integer vector instead of the mask.
    pub static fn lane_spelling(v: *LaneVectorType, inner: bool) -> string {
        var args = "<" + builtin_info(v->lane)->cxx + f", {v->width_bits() / 8}>"
        if v->is_mask && !inner {
            return "::" + LowerTargets::lane_mask() + args
        }

        return "::" + LowerTargets::lane_vec() + args
    }

    /// The pointer type of the raw `f`, `::__kairo_raw_fn<R(A...)>`, `nx` the
    /// exception specification after its signature. A convention leads the
    /// signature: inside a type-id clang takes
    /// `__attribute__((preserve_most)) R(A)`, not a trailing one.
    fn raw_fn_type(self,
                   f:        *FunctionPointerType,
                   const nx: string,
                   subst:    *InstanceEntry? = null,
                   scope:    *Decl? = null) -> string {
        var c = self.c_fn_signature(f, subst, scope)
        if c.size() == 0 {
            c = Speller::call_conv_attr(f->call_conv) + self.fn_signature(
                f,
                subst,
                scope,
            )
        }

        return "::" + LowerTargets::raw_fn() + "<" + c + nx + ">"
    }

    /// `R(A...)`, the function type a `fn(A) -> R` value wraps: each
    /// parameter in its mode's abstract spelling, `!` as `void`. `c`: a
    /// record passed by value or returned is its carrier (c_carrier).
    fn fn_signature(self,
                    f:     *FunctionPointerType,
                    subst: *InstanceEntry? = null,
                    scope: *Decl? = null,
                    c:     bool = false) -> string {
        var ps = ""
        for var i: usize = 0; i < f->params.size(); ++i {
            if i > 0 {
                ps += ", "
            }

            var pt = self._param_type(
                f->params[i],
                f->modes[i],
                false,
                "",
                subst,
                scope,
                false,
                1,
            )

            var p = if (c && f->modes[i] == ParamMode::Value) => (self.c_param_spelling(
                        f->params[i],
                        pt,
                        subst,
                        scope,
                    ))
                    else => pt
            // Clang reads `R(__remove_cvref(...))` as a declarator in
            // parentheses, not as a parameter list; `__typeof__` starts one.
            ps += if (i == 0 && p.starts_with("__remove_cvref(")) => ("__typeof__(" + p + ")")
                  else => p
        }

        // A panicking `fn` type's value returns its panic result (§4.1).
        var *canon = if (f->canonical != &null
                                && isa_and_present<FunctionPointerType>(
                                    canon_unqual(f->canonical),
                                )) => (cast<FunctionPointerType>(
                                unwrap!(canon_unqual(f->canonical)),
                            ))
                            else => f
        var *rt? = if (canon->panic_result != &null) => (canon->panic_result) else => f->return_type
        var rc   = if c => (self.c_carrier(rt, true, subst, scope)) else => ""
        if rc.size() > 0 {
            return rc + f"({ps})"
        }

        return self.decl(rt, f"({ps})", subst, scope)
    }

    /// A parameter's C++ type from its mode (AST/ParamMode.k rules, as
    /// EmitIR documents them). `is_const` is the `const x: T` marker.
    /// `of` is the function the parameter is declared by: a by-value
    /// parameter of a destructive type is a `T&&` only where that
    /// function's signature is Kairo's to choose (value_param_form), so
    /// with none it stays by value.
    fn param_type(self,
                  p:     *Declarations::ParamDecl,
                  subst: *InstanceEntry? = null,
                  scope: *Decl? = null,
                  of:    *Declarations::FunctionDecl? = null) -> string {
        // A type pack is `T...` (the C++ parameter pack); under an instance it
        // is that instance's elements, one parameter each.
        if DeclFacts::param_is_type_pack(p) {
            var *g? = DeclFacts::param_type_pack_param(p)
            var cq  = if (p->is_const) => ("const ") else => ""
            // A by-value (or `@move`) pack is `T&&... xs`: each layer
            // binds its caller's object instead of copying it, and an
            // expansion forwards it on (EmitIR::_pack_expansion). The
            // instance's elements are value types, so under one each is
            // `E&&` and the caller hands it an rvalue (EmitIR::_args).
            var rr = if (Speller::forwarding_pack(p)) => ("&&") else => ""
            var els: [*Type]
            if self.subst_pack(g, subst, &els) {
                var ps = ""
                for var i: usize = 0; i < els.size(); ++i {
                    if i > 0 {
                        ps += ", "
                    }

                    var *e? = canon_unqual(els[i])
                    var er  = rr.copy()
                    if e != &null && (isa<CXXLValueRefType>(e) || isa<CXXRValueRefType>(e)) {
                        er = ""
                    }

                    ps += cq.copy() + self._type(els[i], &null, scope) + er
                }

                return ps
            }

            return cq + self._gparam(unwrap!(g), &null, rr)
        }

        if p->is_pack {
            if p->pack_type == &null {
                self._ice(
                    p->range,
                    "CXXSpell: pack parameter with no slice type; CallLowering stamps it",
                )
            }

            return (if (p->is_const) => ("const ") else => "") + self._type(
                p->pack_type,
                subst,
                scope,
            )
        }

        if Speller::spec_const_ref(p, of) || Speller::_spec_array(p, of) {
            return self._spec_ref(p, "", subst, scope)
        }

        return self._param_type(
            p->type_,
            p->mode,
            Speller::const_param(p),
            "",
            subst,
            scope,
            false,
            DeclFacts::value_param_rule(of, p),
        )
    }

    /// How a plain by-value parameter of type `t` reaches C++ where its
    /// function's signature is Kairo's to choose
    /// (Compiler/Spec/Ownership.md#by-value-parameters): 0 by value, 1 as
    /// `T&&` (a destructive class: its moved-from object needs no
    /// destructor, so a body that moves the value on leaves nothing to
    /// destroy), 2 as `::__kairo_param<T>` (a type a generic parameter
    /// decides, which is `T&&` at a destructive instance and `T` at every
    /// other). The one predicate of every spelling of a parameter and of
    /// every argument passed to one.
    pub static fn value_param_form(t: *Type?) -> u8 {
        if t == &null || t->canonical == &null {
            return 0
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return 0
        }

        // A `@relocatable` record stays by value: in registers, the
        // callee's to destroy. `::__kairo_param<T>` says the same of a `T`
        // that is one (`::__kairo_vf<T>`).
        if AttrFacts::type_is_relocatable(t) {
            return 0
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return if (DeclFacts::type_may_be_destructive(t)) => (2) else => 0
        }

        var *rt? = dyn_cast<RecordType>(c)
        if rt == &null || rt->decl == &null {
            return 0
        }

        var *r?  = Speller::rep(rt->decl)
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(r)
        if cd == &null || DeclFacts::decl_is_imported(r) {
            return 0
        }

        return if (cd->destructive == Declarations::DestructiveFact::Yes) => (1) else => 0
    }

    /// `p`, a parameter of `f`, is declared as a reference to the caller's
    /// object that a body may end (value_param_form is not 0): a plain
    /// by-value parameter of a function that does not keep its by-value
    /// parameters.
    pub static fn value_param_passed_rref(f: *Declarations::FunctionDecl,
                                          p: *Declarations::ParamDecl) -> bool {
        if !DeclFacts::param_is_plain_value(p) {
            return false
        }

        var rule = DeclFacts::value_param_rule(f, p)
        var form = Speller::value_param_form(p->type_)
        return rule != 0 && form != 0 && !(rule == 2 && form == 2)
    }

    /// The body a call of `f` runs, for what MoveCheck reads off it: that of
    /// `f`'s pattern, whichever link of it has one. Null for a call dispatched
    /// through a vtable or an interface's witness, and for a function with no
    /// body in the tree.
    static fn called_body(f: *Declarations::FunctionDecl?) -> *Declarations::FunctionDecl? {
        if f == &null
            || f->abi == Declarations::AbiKind::Virtual
            || f->abi == Declarations::AbiKind::Override
            || f->overrides_virtual
            || DeclFacts::decl_is_requirement(f) {
            return &null
        }

        var *body? = dyn_cast_if_present<Declarations::FunctionDecl>(
            DeclFacts::decl_pattern(f),
        )

        if body == &null {
            body = f
        }

        if body->body_kind != Declarations::FnBodyKind::Block
            && body->body_kind != Declarations::FnBodyKind::Expr {
            body = unsafe (body->definition() as *Declarations::FunctionDecl?)
        }

        if body == &null
            || body->body_kind != Declarations::FnBodyKind::Block
                && body->body_kind != Declarations::FnBodyKind::Expr {
            return &null
        }

        return body
    }

    /// The parameter of called_body(f) that `p`, a parameter of `f`, names
    /// there (ParamDecl::owner), or null.
    pub static fn body_param(f: *Declarations::FunctionDecl?,
                             p: *Declarations::ParamDecl) -> *Declarations::ParamDecl? {
        var *body? = Speller::called_body(f)
        if f == &null || body == &null {
            return &null
        }

        for var i: usize = 0; i < f->params.size() && i < body->params.size(); ++i {
            if f->params[i] == p {
                return body->params[i]
            }
        }

        return &null
    }

    /// A call of `f` must name `f`'s own generic arguments: a parameter
    /// whose type names one is `::__kairo_param<T>`, a non-deduced context
    /// (value_param_passed_rref, DeclFacts::value_param_rule).
    static fn call_names_own_args(f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || f->generic_params.size() == 0 {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            if Speller::own_param_not_deduced(unwrap!(f), f->params[i]) {
                return true
            }
        }

        return false
    }

    /// A parameter of `f` is, or holds, an array C++ deduces nothing from:
    /// one that may be zero-sized is `__kairo_za<E, N, raw>` (_zst_array),
    /// a member of a template its arguments cannot be read back from.
    static fn array_not_deduced(f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || f->generic_params.size() == 0 || DeclFacts::decl_is_imported(f) {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if !is_null_addr(p) && Speller::_holds_open_array(p->type_) {
                return true
            }
        }

        return false
    }

    /// `f` declares a generic default, which C++ is never given: a call that
    /// took it names every argument.
    static fn has_default_arg(f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || DeclFacts::decl_is_imported(f) {
            return false
        }

        for var i: usize = 0; i < f->generic_params.size(); ++i {
            if f->generic_params[i]->default_type != &null {
                return true
            }
        }

        return false
    }

    /// `t` names an array of zst_array_form decided per instance.
    priv static fn _holds_open_array(t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c = if (t->canonical != &null) => (unwrap!(t->canonical)) else => unwrap!(t)
        if !c->is_dependent() && !c->is_instantiation_dependent() {
            return false
        }

        match c->kind {
            case TypeKind::QualifiedType {
                return Speller::_holds_open_array(cast<QualifiedType>(c)->inner)
            } case TypeKind::PointerType {
                return Speller::_holds_open_array(cast<PointerType>(c)->pointee)
            } case TypeKind::NullableType {
                return Speller::_holds_open_array(cast<NullableType>(c)->inner)
            } case TypeKind::FixedArrayType {
                return zst_array_form(c)
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    if Speller::_holds_open_array(*r->args.get(i)) {
                        return true
                    }
                }

                return false
            } default {
                return false
            }
        }
    }

    /// The overloads C++ can deduce of a generic function whose own `T` is
    /// `::__kairo_param<T>` (call_names_own_args), none for any other.
    /// Kairo names `f`'s arguments at every call it can; C++ code, a call
    /// clang resolves per instance (a `: type` body) and a pack element's
    /// call deduce, and land here. Each forwards to `f` with its arguments
    /// named, deducing each such parameter as by value would: one takes it
    /// as a `const&` and copies it, viable only where it can be copied, so
    /// a type that cannot is an error at the call as a by-value parameter's
    /// copy is; the other takes an rvalue as `T&&` and moves it on (only
    /// where every such parameter is a bare `T`). The leading empty pack
    /// takes every named argument, so a call that names them never picks
    /// either. `ext`: an extension member (a static of its scope, receiver
    /// first); `owner`: a method's record. `body`: the definitions, the
    /// name qualified by `qual` (an out-of-line member), else declarations.
    /// One string each.
    fn deducing_overloads(self,
                          f:          *Declarations::FunctionDecl,
                          ext:        *Declarations::ExtensionDecl?,
                          owner:      *Decl?,
                          const qual: string,
                          body:       bool) -> [string] {
        var out: [string]
        // C++ code, which the overload is for, has no unit class to deduce.
        if !Speller::call_names_own_args(f) || Speller::is_fn_spec(f) || self.in_void_form(f) != 0 {
            return out
        }

        var s = self._deducing_one(f, ext, owner, qual, body, false)
        if s.size() == 0 {
            return out
        }

        out.push(s)
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if Speller::own_param_not_deduced(f, p) && !isa_and_present<GenericParamType>(
                canon_unqual(unwrap!(p->type_)->canonical),
            ) {
                return out
            }
        }

        var r = self._deducing_one(f, ext, owner, qual, body, true)
        if r.size() > 0 {
            out.push(r)
        }

        return out
    }

    /// One of deducing_overloads' two: `rvalue` the `T&&` one.
    priv fn _deducing_one(self,
                          f:          *Declarations::FunctionDecl,
                          ext:        *Declarations::ExtensionDecl?,
                          owner:      *Decl?,
                          const qual: string,
                          body:       bool,
                          rvalue:     bool) -> string {
        // `template <` then the head's own parameters, after the pack.
        var head = self.template_head(f)
        var open = "template <"
        if head.size() <= open.size() || !has_at(head, 0, open) {
            return ""
        }

        var dd = LowerTargets::deduce_pack()
        var s  = open.copy() + "class... " + dd + ", " + head[open.size()..]

        if !body && f->is_noreturn {
            s += "[[noreturn]] "
        }

        if !body && f->panic_result != &null {
            s += "[[nodiscard]] "
        }

        var is_method = owner != &null && f->is_method()
        if !body && (ext != &null || owner != &null && !is_method) {
            s += "static "
        }

        // A constant expression that deduces reaches `f` through this one
        s += Speller::compile_time_kw(f)
        s += self.declared_return(f, owner)
        s += " "
        if body && qual.size() > 0 {
            s += qual.copy() + "::"
        }

        var nm = self.leaf(f)
        s += nm.copy() + "("
        var args       = ""
        var cond       = ""
        var k:   usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self && ext == &null {
                continue
            }

            var an = LowerTargets::forwarder_arg(k)
            if k > 0 {
                s += ", "
                args += ", "
            }

            if p->is_self {
                s += self.ext_receiver(f, unwrap!(ext)) + " " + an
                args += an
            } else if Speller::own_param_not_deduced(f, p) {
                var ty = self.decl(unwrap!(p->type_), "", &null, owner)
                var pv = "static_cast<::" + LowerTargets::value_param() + "<" + ty + ">>("
                if rvalue {
                    s += self.decl(unwrap!(p->type_), "&& " + an, &null, owner)
                    args += pv + "static_cast<" + ty + "&&>(" + an + "))"
                    cond += " && !__is_reference(" + ty + ")"
                } else {
                    s += self.decl(unwrap!(p->type_), "const& " + an, &null, owner)
                    args += pv + "const_cast<" + ty + "&>(" + an + "))"
                    cond += " && ::" + LowerTargets::copyable_trait() + "<" + ty + ">"
                }
            } else {
                s += self.param_decl(p, an, &null, owner, f)
                args += "static_cast<decltype(" + an + ")&&>(" + an + ")"
            }

            k += 1
        }

        s += ")"
        if is_method && f->is_const() {
            s += " const"
        }

        if f->no_unwind {
            s += " noexcept"
        }

        // No `=` in it: a header layout reads a line holding one as no plain
        // prototype (TextSink::_chunk_kind_).
        s += " requires (!sizeof...(" + dd + ")" + cond + ")"
        if !body {
            return s + ";"
        }

        // The head's names: the representative's, as template_head spells
        // them.
        var *hd? = Speller::rep(f)
        if hd == &null
            || DeclFacts::decl_generic_params(hd).size() != DeclFacts::decl_generic_params(
                f,
            ).size() {
            hd = f
        }

        s += " { return " + nm + "<"
        var tps = Speller::template_params(hd)
        for var i: usize = 0; i < tps.size(); ++i {
            if i > 0 {
                s += ", "
            }

            s += self.tparam_name(tps[i], hd)
        }

        return s + ">(" + args + "); }"
    }

    /// `p` of `f` is `::__kairo_param<T>` over a type naming a generic
    /// parameter `f` declares: C++ deduces nothing from it.
    static fn own_param_not_deduced(f: *Declarations::FunctionDecl,
                                    p: *Declarations::ParamDecl?) -> bool {
        return p != &null
            && Speller::value_param_passed_rref(f, unwrap!(p))
            && DeclFacts::type_names_param_of(p->type_, f)
    }

    /// The parameter is spelled as a `const` one: written `const x: T`, or a
    /// by-value COPY record its function never mutates
    /// (ParamPassInference). Only a record is ever inferred, so an inferred
    /// one always takes _param_type's `const T&` arm; a written `const` on a
    /// scalar stays `const T`.
    static fn const_param(p: *Declarations::ParamDecl?) -> bool {
        return p != &null && (p->is_const || p->inferred_const)
    }

    /// A by-value parameter of `f` that C++ declares as a reference,
    /// `const T&` (a concrete record, `const` or inferred): its `fn` type's
    /// by-value parameter is a different C++ type, so a `fn` value of `f`
    /// goes through an adapter (EmitIR::_fn_ref_adapter).
    pub static fn by_ref_value_param(p: *Declarations::ParamDecl?) -> bool {
        if p == &null || p->is_self || p->is_pack || p->mode != ParamMode::Value {
            return false
        }

        if !Speller::const_param(p) {
            return false
        }

        if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
            return false
        }

        var *c? = unwrap!(p->type_)->canonical
        return Speller::const_record(c) && !unwrap!(c)->is_dependent()
    }

    /// A `const` parameter of canonical `c` is a `const T&`: a record, or a
    /// `T?` whose payload is one or a type parameter. The `T?` is a record
    /// in every instance and is handed on as its payload is, so by value a
    /// move-only payload could not be passed at all. A generic record's own
    /// instance type (`const other: Q<T>`) is a record in every instance too.
    static fn const_record(c: *Type?) -> bool {
        if c == &null {
            return false
        }

        if c->kind == TypeKind::RecordType {
            return true
        }

        var *pay? = strip_nullables(c)
        if pay == c || pay == &null {
            return false
        }

        return pay->kind == TypeKind::RecordType
            || pay->kind == TypeKind::GenericParamType && !cast<GenericParamType>(pay)->is_pack
    }

    /// `t` as FFI function `f` declares it, a parameter's type or the
    /// result, when `t` is a pointer to an array, or "". C writes `int
    /// (*)[2]`, so does a header's declaration of the same function, and the
    /// array record pointer every other site spells would conflict with it
    /// (or mangle another C++ symbol). `name` lands in the declarator; empty,
    /// the type is one specifier, `__typeof__(signed int (*)[2])`, for a
    /// result or a cast.
    fn ffi_array_ptr(self,
                     f:          *Declarations::FunctionDecl?,
                     t:          *Type?,
                     const name: string = "",
                     by_ref:     bool = false) -> string {
        if f == &null
            || t == &null
            || t->canonical == &null
            || f->is_imported()
            || !f->has_ffi_linkage()
            || f->panic_result != &null {
            return ""
        }

        var *pt? = dyn_cast_if_present<PointerType>(canon_unqual(t->canonical))
        if pt == &null || !isa_and_present<FixedArrayType>(canon_unqual(pt->pointee)) {
            return ""
        }

        var amp = if (by_ref) => ("&") else => ""
        if name.size() > 0 {
            return self.decl(pt->pointee, "*" + amp + name)
        }

        return "__typeof__(" + self.decl(pt->pointee, "*" + amp) + ")"
    }

    /// ffi_array_ptr for parameter `p` of `f`; an `@inout` one is C's `int (*&)[2]`.
    fn ffi_array_param(self,
                       f:          *Declarations::FunctionDecl?,
                       p:          *Declarations::ParamDecl?,
                       const name: string = "") -> string {
        if p == &null
            || p->is_self
            || p->is_pack
            || p->mode != ParamMode::Value && p->mode != ParamMode::Inout {
            return ""
        }

        return self.ffi_array_ptr(
            f,
            p->type_,
            name,
            p->mode == ParamMode::Inout,
        )
    }

    /// `type name` for a parameter, name folded into the declarator for
    /// EVERY type, never `param_type(p) + " " + name`: a function pointer
    /// spelled that way is `U(*)(T) f`, which clang reads as a cast-like
    /// expression ("expected ')'", "undeclared identifier 'f'"); the name
    /// belongs inside, `U (*f)(T)`. An array is still its own branch:
    /// `[T; N]` is passed by reference (`const T (&xs)[N]` / `T (&xs)[N]`),
    /// never by value (StmtTyping rejects that). Empty `name` is the
    /// abstract form. `scope` as for _type.
    fn param_decl(self,
                  p:          *Declarations::ParamDecl,
                  const name: string,
                  subst:      *InstanceEntry? = null,
                  scope:      *Decl? = null,
                  of:         *Declarations::FunctionDecl? = null) -> string {
        var *c?  = if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
        var *ra? = runtime_array_of(c)
        if !p->is_pack && ra != &null {
            // C's form of it, as of a fixed array's: the pointer
            if ffi_runtime_array(of, p) != &null {
                var e = self.value_specifier(unwrap!(ra)->element, subst, scope)
                if p->is_const {
                    e += " const"
                }

                return self._join(e + "*", name)
            }

            return self._join(self.rta_view(unwrap!(ra), p->is_const, subst, scope), name)
        }

        if Speller::_spec_array(p, of) {
            return self._spec_ref(p, name, subst, scope)
        }

        if !p->is_pack && c != &null && unwrap!(canon_unqual(c))->kind == TypeKind::FixedArrayType {
            if p->mode == ParamMode::Value && !p->is_const {
                self._ice(
                    p->range,
                    "CXXSpell: array parameter by value; StmtTyping must reject it",
                )
            }

            if Speller::decl_param_pass(p, of) == ParamPass::ConstRef {
                return self._const_array_ref(
                    canon_unqual(c),
                    name,
                    subst,
                    scope,
                )
            }

            return self.decl(canon_unqual(c), "&" + name, subst, scope, true)
        }

        var ca = self.ffi_array_param(of, p, name)
        if ca.size() > 0 {
            return ca
        }

        if p->is_pack {
            var s = self.param_type(p, subst, scope)
            if name.size() > 0 {
                s += " " + name
            }

            return s
        }

        if Speller::spec_const_ref(p, of) {
            return self._spec_ref(p, name, subst, scope)
        }

        return self._param_type(
            p->type_,
            p->mode,
            Speller::const_param(p),
            name,
            subst,
            scope,
            false,
            DeclFacts::value_param_rule(of, p),
        )
    }

    /// The mode's reference and the const marker folded into decl(), so a
    /// name lands inside the declarator: `@inout` on a function pointer is
    /// `U (*&f)(T)`, which decl() brackets as it does any `*`/`&` declarator.
    /// A `fn` type's parameter `t` in mode `mode`, declared as `name`
    /// (a wrapper lambda's parameter, EmitIR::_fn_effect_value).
    fn param_named(self, t: *Type, mode: ParamMode, const name: string) -> string {
        return self._param_type(t, mode, false, name, &null, &null, false, 1)
    }

    /// A closure's parameter `p`, declared as `name`. The `fn` value is
    /// built from the lambda's own function pointer, so the lambda's C++
    /// function type is the one its `fn` type spells (fn_signature): each
    /// parameter is that type's parameter for its mode, and a written
    /// `const` qualifies the parameter itself, which C++ leaves out of the
    /// function type.
    fn closure_param(self, p: *Declarations::ParamDecl, const name: string) -> string {
        if p->is_pack || DeclFacts::param_is_type_pack(p) {
            return self.param_decl(p, name)
        }

        return self._param_type(
            p->type_,
            p->mode,
            p->is_const,
            name,
            &null,
            &null,
            true,
            1,
        )
    }

    /// How the backend passes a parameter `t` in mode `mode`: the one
    /// decision _param_type spells, and the C++ parameter type a header's
    /// declaration is compared with (RedeclMerge R(d)). `is_const` is the
    /// `const x: T` marker; with `fn_param` it stays on the parameter (a
    /// closure's, whose type is its `fn` type's), and without it a record
    /// or a type parameter is passed by `const` reference. `rref`: which of
    /// value_param_form's spellings a plain by-value parameter takes
    /// (DeclFacts::value_param_rule: 0 none, 1 both, 2 the `T&&` of a type
    /// that names no parameter only); a `fn` type's and a closure's take
    /// both.
    pub static fn param_pass(t:        *Type?,
                             mode:     ParamMode,
                             is_const: bool,
                             fn_param: bool = false,
                             rref:     u8 = 0) -> ParamPass {
        // `[T; N]` is never passed by value: a Value-mode array is a
        // `const` parameter's reference, in a `fn` type as in param_decl.
        if mode == ParamMode::Value && t != &null && t->canonical != &null {
            var *ac? = canon_unqual(t->canonical)
            if ac != &null && ac->kind == TypeKind::FixedArrayType {
                return ParamPass::ConstRef
            }
        }

        // `const T&` only from a stamped `@copy fn X(self, const other: Self)`
        // (ClassLifecycle); nothing else sets Inout together with `const`.
        if mode == ParamMode::Inout {
            return if (is_const) => (ParamPass::ConstRef) else => ParamPass::Ref
        }

        if mode == ParamMode::Move {
            return ParamPass::RRef
        }

        // A closure's `const x: T` of a type its `fn` type passes as a
        // reference (value_param_form) is that reference: the lambda's
        // function type must be the `fn` type's, and a `const T&&` is
        // another type. The `const` is Kairo's check either way.
        var form = Speller::value_param_form(t)
        if is_const && fn_param && rref == 1 && form != 0 {
            is_const = false
        }

        if is_const && (fn_param || Speller::is_pointer(t)) {
            return ParamPass::Value
        }

        if is_const {
            // A bare type parameter (it may be a record: a `const k: K`
            // lookup in a `{K: V}` must not copy a string key per call) is
            // a reference whose `const` an instance may already carry; a
            // record is `const T&`; anything else `const T`, by value.
            var *c? = unwrap!(t)->canonical
            if c != &null
                && c->kind == TypeKind::GenericParamType
                && !cast<GenericParamType>(c)->is_pack {
                return ParamPass::TypeParamRef
            }

            if Speller::const_record(c) {
                return ParamPass::ConstRef
            }

            return ParamPass::Value
        }

        if rref != 0 {
            if form == 1 {
                return ParamPass::RRef
            }

            if form == 2 && rref == 1 {
                return ParamPass::Wrapped
            }
        }

        return ParamPass::Value
    }

    /// `p`, a parameter of explicit function specialization `of`, is the
    /// `const&` its primary declares (`const x: U`, of any `U`): C++ matches
    /// the two signatures exactly, so the primary's decides and the
    /// specialization's own type, a scalar or a pointer, does not.
    static fn spec_const_ref(p:  *Declarations::ParamDecl,
                             of: *Declarations::FunctionDecl?) -> bool {
        if !p->is_const || p->mode != ParamMode::Value {
            return false
        }

        var *q? = Speller::_primary_param(p, of)
        if q == &null {
            return false
        }

        var pass = Speller::decl_param_pass(
            unwrap!(q),
            dyn_cast_if_present<Declarations::FunctionDecl>(
                DeclFacts::decl_instantiated_from(of),
            ),
        )

        return pass == ParamPass::TypeParamRef || pass == ParamPass::ConstRef
    }

    /// `p`, a parameter of explicit function specialization `of`, is a fixed
    /// array where its primary writes a bare type parameter (`@inout x: U`):
    /// U is bound to the array's record, so a reference to that is the type.
    priv static fn _spec_array(p:  *Declarations::ParamDecl,
                               of: *Declarations::FunctionDecl?) -> bool {
        if p->type_ == &null || !Speller::is_array_record(p->type_) {
            return false
        }

        var *q? = Speller::_primary_param(p, of)
        return q != &null
            && q->type_ != &null
            && isa_and_present<GenericParamType>(
                canon_unqual(unwrap!(q->type_)->canonical),
            )
    }

    /// The parameter of the primary that `p` of explicit function
    /// specialization `of` stands for, null for any other function's.
    priv static fn _primary_param(p:  *Declarations::ParamDecl,
                                  of: *Declarations::FunctionDecl?) -> *Declarations::ParamDecl? {
        if of == &null
            || p->is_self
            || p->is_pack
            || of->member_spec_of != &null
            || DeclFacts::decl_spec_kind(of) != Declarations::SpecKind::Explicit {
            return &null
        }

        var *prim? = dyn_cast_if_present<Declarations::FunctionDecl>(
            DeclFacts::decl_instantiated_from(of),
        )

        for var i: usize = 0; prim != &null && i < of->params.size() && i < prim->params.size(); ++i {
            if of->params[i] == p {
                return prim->params[i]
            }
        }

        return &null
    }

    /// The pass of `f`'s parameter `p` as param_decl spells it.
    pub static fn decl_param_pass(p:  *Declarations::ParamDecl,
                                  of: *Declarations::FunctionDecl? = null) -> ParamPass {
        if p->is_pack {
            return ParamPass::Pack
        }

        var *c? = if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
        if runtime_array_of(c) != &null {
            // the view, or the pointer an `ffi "c"` function takes
            return ParamPass::Value
        }

        if c != &null && unwrap!(canon_unqual(c))->kind == TypeKind::FixedArrayType {
            return if (p->is_const) => (ParamPass::ConstRef) else => ParamPass::Ref
        }

        if Speller::spec_const_ref(p, of) {
            return ParamPass::ConstRef
        }

        return Speller::param_pass(
            p->type_,
            p->mode,
            Speller::const_param(p),
            false,
            DeclFacts::value_param_rule(of, p),
        )
    }

    /// `t` in mode `mode`, declared as `name`: the one spelling of a
    /// parameter, for a declaration, a `fn` type and a closure alike, as
    /// param_pass decides it.
    priv fn _param_type(self,
                        t:          *Type?,
                        mode:       ParamMode,
                        is_const:   bool,
                        const name: string,
                        subst:      *InstanceEntry?,
                        scope:      *Decl?,
                        fn_param:   bool = false,
                        rref:       u8 = 0) -> string {
        var *ra? = runtime_array_of(t)
        if ra != &null {
            // never by value: a Value-mode one is a `const` parameter's view,
            // in a `fn` type, which has no `const` of its own, as in a
            // declaration
            return self._join(
                self.rta_view(
                    unwrap!(ra),
                    is_const || mode == ParamMode::Value,
                    subst,
                    scope,
                ),
                name,
            )
        }

        // A unit holds nothing to share or write back: by value in every mode.
        if Speller::is_unit(t) {
            return self._join(Speller::unit_spelling(), name)
        }

        var pass = Speller::param_pass(t, mode, is_const, fn_param, rref)
        if pass == ParamPass::Ref {
            return self.decl(t, self._ref_declarator("&", name), subst, scope)
        }

        if pass == ParamPass::RRef {
            return self.decl(t, self._ref_declarator("&&", name), subst, scope)
        }

        if pass == ParamPass::ConstRef {
            if mode == ParamMode::Value {
                var *ac? = canon_unqual(unwrap!(t)->canonical)
                if ac != &null && ac->kind == TypeKind::FixedArrayType {
                    return self._const_array_ref(ac, name, subst, scope)
                }
            }

            return "const " + self.decl(
                t,
                self._ref_declarator("&", name),
                subst,
                scope,
            )
        }

        // East const for the parameter: an instance's explicit
        // instantiation spells T as text (`int *`), and `const int *&`
        // would be a reference to a pointer to const, not `T const&`.
        if pass == ParamPass::TypeParamRef {
            return self.decl(
                t,
                self._ref_declarator(
                    if (self._subst_is_const(t, subst)) => ("&") else => "const&",
                    name,
                ),
                subst,
                scope,
            )
        }

        if pass == ParamPass::Wrapped {
            var s = "::" + LowerTargets::value_param() + "<" + self.decl(
                t,
                "",
                subst,
                scope,
            ) + ">"
            return if (name.size() > 0) => (s + " " + name) else => s
        }

        if is_const && (fn_param || Speller::is_pointer(t)) {
            return self.const_decl(t, name, subst, scope)
        }

        if is_const {
            return "const " + self.decl(t, name, subst, scope)
        }

        return self.decl(t, name, subst, scope)
    }

    /// `p` declared as `name`, the reference spec_const_ref or _spec_array
    /// says it is.
    priv fn _spec_ref(self,
                      p:          *Declarations::ParamDecl,
                      const name: string,
                      subst:      *InstanceEntry?,
                      scope:      *Decl?) -> string {
        var is_const = p->type_ != &null && canon_has_const(unwrap!(p->type_)->canonical)
        var sigil    = if (is_const) => ("&") else => "const&"
        if p->mode != ParamMode::Value {
            sigil = if (p->mode == ParamMode::Move) => ("&&") else => "&"
        }

        if Speller::is_array_record(p->type_) {
            return self._join(
                self.type_specifier(p->type_, subst, scope) + " " + sigil,
                name,
            )
        }

        return self.decl(
            p->type_,
            self._ref_declarator(sigil, name),
            subst,
            scope,
        )
    }

    /// `t name` for a binding declared `const` (`const p: *T`, a parameter,
    /// local, field or global). The `const` freezes the binding itself: on
    /// a pointer it follows the `*` (`T *const p`), since a prefix would
    /// make the pointee const, which `const p: *T` leaves writable. Empty
    /// `name` is the abstract form (`T *const`).
    fn const_decl(self,
                  t:          *Type?,
                  const name: string,
                  subst:      *InstanceEntry? = null,
                  scope:      *Decl? = null) -> string {
        if Speller::is_pointer(t) {
            return self.decl(
                t,
                if (name.size() > 0) => ("const " + name) else => "const",
                subst,
                scope,
            )
        }

        return "const " + self.decl(t, name, subst, scope)
    }

    /// The pointer to a const `t`, a place's type as declared: `const T *`,
    /// `T *const *` for a pointer, `const T (*)[N]` for an array.
    fn const_pointer(self, t: *Type?) -> string {
        var *c? = if (t != &null) => (t->canonical) else => &null
        if ((canon_quals(c) | Speller::array_quals(c)) & QUAL_CONST) != 0 {
            return self.decl(t, "*")
        }

        if Speller::is_array_record(c) && Speller::is_pointer(c) {
            return self.decl(t, "const (*)")
        }

        return self.const_decl(t, "*")
    }

    /// `t` is a pointer, safe or unsafe, or an array of them (at any
    /// rank): a `const` on such a binding goes in the declarator, after the
    /// `*`.
    /// `t` is `void` as a value (a local, a parameter): spelled
    /// unit_spelling(), since C++'s `void` is no object or parameter type.
    /// A result stays C++'s `void`, and a pointee too (`*void` is `void*`).
    static fn is_unit(t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        return c != &null
            && isa<BuiltinType>(c)
            && cast<BuiltinType>(c)->builtin == BuiltinKind::Void
    }

    /// `::__kairo_atomic<T>` for a `T` with no qualifier.
    priv fn _atomic_class(self, t: *Type?, subst: *InstanceEntry?, scope: *Decl?) -> string {
        return "::" + LowerTargets::atomic_type() + "<" + self._type(
            t,
            subst,
            scope,
        ) + ">"
    }

    /// The atomic type `t`. The class is a type-specifier whatever its T is, so
    /// a `const` in front is the place's, of a pointer's too.
    priv fn _atomic_type(self, t: *Type?, subst: *InstanceEntry?, scope: *Decl?) -> string {
        return Speller::quals_prefix(canon_quals(t) & ~QUAL_ATOMIC) + self._atomic_class(
            canon_unqual(t),
            subst,
            scope,
        )
    }

    /// `const ` and `volatile ` for `quals` (canon_quals), before a type. An
    /// atomic type is a class (_atomic_type): a caller that has the bit here
    /// would write the place as a plain T.
    static fn quals_prefix(quals: u8) -> string {
        if (quals & QUAL_ATOMIC) != 0 {
            kairo::std::ice_fail(
                "CXXSpell: 'atomic' written as a qualifier; Speller::_atomic_type owns it",
            )
        }

        var pq = ""
        if (quals & QUAL_CONST) != 0 {
            pq += "const "
        }

        if (quals & QUAL_VOLATILE) != 0 {
            pq += "volatile "
        }

        return pq
    }

    static fn unit_spelling() -> string {
        return "::" + LowerTargets::unit_type()
    }

    /// The unit class as `t` (a `void`, maybe qualified) holds it: `const void`
    /// stays const, since a reference to it binds to a const unit.
    static fn unit_of(t: *Type?) -> string {
        var *c? = if (t != &null) => (unwrap!(t)->canonical) else => &null
        if isa_and_present<QualifiedType>(c)
            && (cast<QualifiedType>(unwrap!(c))->quals & QUAL_CONST) != 0 {
            return "const " + Speller::unit_spelling()
        }

        return Speller::unit_spelling()
    }

    /// `decl` for what holds a `t`: a member, a payload, a constructor
    /// parameter, a zero-sized wrapper's argument. A `void` there is the unit
    /// class.
    fn value_decl(self,
                  t:          *Type?,
                  const name: string,
                  subst:      *InstanceEntry? = null,
                  scope:      *Decl? = null) -> string {
        if Speller::is_unit(t) {
            return self._join(Speller::unit_of(t), name)
        }

        return self.decl(t, name, subst, scope)
    }

    /// `type_specifier` for the element of a runtime array and the like: a
    /// `void` is the unit class.
    fn value_specifier(self,
                       t:     *Type?,
                       subst: *InstanceEntry? = null,
                       scope: *Decl? = null) -> string {
        if Speller::is_unit(t) {
            return Speller::unit_of(t)
        }

        return self.type_specifier(t, subst, scope)
    }

    static fn is_pointer(t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(t->canonical)
        while c != &null && c->kind == TypeKind::FixedArrayType {
            c = canon_unqual(cast<FixedArrayType>(c)->element)
        }

        return c != &null && c->kind == TypeKind::PointerType
    }

    /// A `const` array parameter `name`, passed by reference: `const T
    /// (&a)[N]`, or `T *const (&a)[N]` for an array of pointers, whose
    /// pointees stay writable.
    priv fn _const_array_ref(self,
                             a:          *Type?,
                             const name: string,
                             subst:      *InstanceEntry?,
                             scope:      *Decl?) -> string {
        if Speller::is_pointer(a) {
            return self.decl(a, "const (&" + name + ")", subst, scope)
        }

        return "const " + self.decl(a, "&" + name, subst, scope, true)
    }

    /// `& name`, keeping the `T& x` spelling the printed C++ has always had
    /// (and that tests match); bare `&` for the abstract form.
    /// `t` is a type parameter that `subst` binds to a const type, so a
    /// `const` written on it in the pattern is already in its spelling.
    priv fn _subst_is_const(self, t: *Type?, subst: *InstanceEntry?) -> bool {
        if t == &null || subst == &null || t->canonical == &null {
            return false
        }

        var *g? = dyn_cast_if_present<GenericParamType>(t->canonical)
        if g == &null || g->is_pack {
            return false
        }

        var *b? = self.subst_for(g, subst)
        return b != &null && b->canonical != &null && canon_has_const(b->canonical)
    }

    priv fn _ref_declarator(self, sigil: string, const name: string) -> string {
        if name.size() == 0 {
            return sigil
        }

        return sigil + " " + name
    }

    /// `<a, b>` from an instance's args or a pattern's own params.
    /// The fixed-width builtin `k` IS in C++ on this target: `usize` /
    /// `isize` become the integer of the pointer width where the target
    /// says size_t / ptrdiff_t is it (target.usize_is_fixed, as RedeclMerge
    /// and PanicTypeIds read it); `k` itself otherwise, and on Darwin,
    /// where they are C++ types of their own. An unfilled invocation is the
    /// 64-bit host.
    fn size_fold(self, k: BuiltinKind) -> BuiltinKind {
        return Speller::sized_kind(self._cg->ctx, k)
    }

    /// The number type that a field of type `t` holds, in a `?` or not, size-folded:
    /// COUNT where it is no number, an f256 or f512, or known per instance only.
    pub static fn held_number(ctx: *ASTContext, t: *Type?) -> BuiltinKind {
        var *c? = canon_unqual(t)
        var *n? = dyn_cast_if_present<NullableType>(c)
        var *b? = dyn_cast_if_present<BuiltinType>(
            if (n != &null) => (canon_unqual(n->inner)) else => c,
        )

        if b == &null {
            return BuiltinKind::COUNT
        }

        var small = b->builtin == BuiltinKind::F8E4M3 || b->builtin == BuiltinKind::F8E5M2
        var held = small || builtin_info(b->builtin)->is_integer() || Speller::ieee_float(b)
        return if (held) => (Speller::sized_kind(ctx, b->builtin)) else => BuiltinKind::COUNT
    }

    /// size_fold, for a reader with no speller.
    pub static fn sized_kind(ctx: *ASTContext, k: BuiltinKind) -> BuiltinKind {
        if k != BuiltinKind::USize && k != BuiltinKind::ISize {
            return k
        }

        var sgn         = k == BuiltinKind::ISize
        var fixed       = true
        var pw:   usize = 64
        var *ci         = ctx->ci
        if !is_null_addr(ci) {
            fixed = if (sgn) => (ci->target.isize_is_fixed) else => ci->target.usize_is_fixed
            if ci->target.pointer_width != (0 as usize) {
                pw = ci->target.pointer_width
            }
        }

        if !fixed {
            return k
        }

        if pw == (16 as usize) {
            return if (sgn) => (BuiltinKind::I16) else => BuiltinKind::U16
        }

        if pw == (32 as usize) {
            return if (sgn) => (BuiltinKind::I32) else => BuiltinKind::U32
        }

        if pw == (64 as usize) {
            return if (sgn) => (BuiltinKind::I64) else => BuiltinKind::U64
        }

        return k
    }

    /// `<...>` of `args`, arguments of the generic `of` (type_arg). A pack
    /// argument from `whole_pack_from` on is spelled expanded (`T...`) even
    /// inside the `for` over that pack, unless it is one element of it
    /// (_whole_pack); before it, it is one element (pack_start, pack_elem),
    /// unless it was written expanded (written_arg).
    /// An imported template (`raw_arrays`) was written against C++'s `void`
    /// and its arrays.
    fn args_str(self,
                const args:      [*Type],
                subst:           *InstanceEntry? = null,
                scope:           *Decl? = null,
                raw_arrays:      bool = false,
                whole_pack_from: usize = 0,
                of:              *Decl? = null) -> string {
        var s = "<"
        for var i: usize = 0; i < args.size(); ++i {
            if i > 0 {
                s += ", "
            }

            var *a  = (args)[i]
            var *g? = dyn_cast_if_present<GenericParamType>(a->canonical)
            if g != &null {
                if g->is_pack && self._whole_pack(a, unwrap!(g), i >= whole_pack_from) {
                    s += self._gparam(unwrap!(g), subst)
                    continue
                }

                a = unwrap!(g)
            }

            // An imported C++ template's argument is the header's own type
            // (`std::array<int[2], 3>` is the type a C++ caller names); a
            // Kairo template's holds a fixed array as its record.
            var by = self.arm_of.copy()
            var each = by.size() > 0
                && !isa_and_present<TypeExpr>(canon_unqual(a->canonical))
                && !self.names_dependent(a->canonical, false)
            if each {
                self.arm_of = ""
                s += "typename ::" + LowerTargets::memberwise_at_choice() + "<"
            }

            s += if (raw_arrays) => (self._type(a, subst, scope))
                 else => self.type_arg(a, of, i, subst, scope)
            if each {
                s += ", " + by + ">::type"
                self.arm_of = by
            }
        }

        s += ">"
        return s
    }

    /// Argument `a`, the pack `g`, is every element of it: `T...`, or `T`
    /// where a pack parameter takes it (`at_pack`). Not `T` as a call wrote
    /// it in a loop over the pack, nor the element a type holds there.
    priv fn _whole_pack(self, a: *Type, g: *GenericParamType, at_pack: bool) -> bool {
        if isa<PackExpansionType>(a) {
            return true
        }

        var written = !isa<GenericParamType>(a)
        return at_pack && g->element_of == &null && !(written && self.pack_elem(g).size() > 0)
    }

    /// The spelling of `t` names a parameter C++ has yet to bind: `t` depends on
    /// one, or with `in_arm` an arm of a field's choice is spelled (arm_of).
    fn names_dependent(self, t: *Type?, in_arm: bool = true) -> bool {
        return in_arm && self.arm_of.size() > 0
            || t != &null && (t->is_dependent() || t->is_instantiation_dependent())
    }

    /// `a` as argument `i` of the generic `of`: a `void` is the unit class
    /// where `of` holds an object of it, C++ having none of that type, and
    /// C++'s `void` where it only points to one (void_param_holds). With no
    /// `of`, the unit class.
    fn type_arg(self,
                a:     *Type,
                of:    *Decl?,
                i:     usize,
                subst: *InstanceEntry? = null,
                scope: *Decl? = null) -> string {
        if of == &null || self.void_param_holds(of, i) {
            return self.value_specifier(a, subst, scope)
        }

        var *g? = dyn_cast_if_present<GenericParamType>(
            canon_unqual(a->canonical),
        )

        var s = if (g != &null) => (self.void_form_param(
                    unwrap!(g),
                    canon_quals(a->canonical),
                    subst,
                ))
                else => ""
        return if (s.size() > 0) => (s) else => self.type_specifier(a, subst, scope)
    }

    /// # Dependent-qualified names

    /// `Q::leaf`, a member type named through the record type `record`:
    /// `typename Q::leaf` when Q is dependent, and with `args`
    /// `typename Q::template leaf<args>`. This is the one place a member of
    /// a dependent type is spelled; a nested type of a generic record, an
    /// associated type (`T::Bar`), a generic associated type
    /// (`T::Bar<U>`) and a member-template call (`x.template f<U>()`) are
    /// all the same C++ rule: inside a template, a name qualified by a
    /// dependent type is assumed to be neither a type nor a template unless
    /// it says so, and spelling it twice is how the two copies drift.
    ///
    /// A non-dependent Q drops both keywords. C++ allows them there, but Q is
    /// then a concrete class whose members are looked up at once, so they
    /// say nothing. `subst` and `scope` are passed through to Q's spelling
    /// and to `args`. Q's top-level cv is dropped: it qualifies the object,
    /// not the scope a member is named from.
    fn dependent_member_type(self,
                             record:     *Type?,
                             const leaf: string,
                             args:       unsafe *[*Type] = &null,
                             subst:      *InstanceEntry? = null,
                             scope:      *Decl? = null) -> string {
        if record == &null || record->canonical == &null {
            kairo::std::ice_fail(
                "CXXSpell: dependent_member_type with no canonical qualifier",
            )
        }

        var *q?   = canon_unqual(record->canonical)
        var targs = ""
        if args != &null && args->size() > 0 {
            targs = self.args_str(*args, subst, scope)
        }

        return Speller::_member_type(
            self._type(q, subst, scope),
            self.arm_of.size() > 0 || unwrap!(q)->is_dependent(),
            leaf,
            targs,
        )
    }

    /// `t` names an associated type anywhere inside it (`Self::Node`,
    /// `[Self::Node]`): a witness member whose signature does is served by
    /// the specializations alone (EmitWitness).
    static fn mentions_assoc(t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::AssocType {
                return true
            } case TypeKind::QualifiedType {
                return Speller::mentions_assoc(cast<QualifiedType>(c)->inner)
            } case TypeKind::PointerType {
                return Speller::mentions_assoc(cast<PointerType>(c)->pointee)
            } case TypeKind::NullableType {
                return Speller::mentions_assoc(cast<NullableType>(c)->inner)
            } case TypeKind::FixedArrayType {
                return Speller::mentions_assoc(cast<FixedArrayType>(c)->element)
            } case TypeKind::CXXLValueRefType {
                return Speller::mentions_assoc(
                    cast<CXXLValueRefType>(c)->referee,
                )
            } case TypeKind::CXXRValueRefType {
                return Speller::mentions_assoc(
                    cast<CXXRValueRefType>(c)->referee,
                )
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    if Speller::mentions_assoc(*r->args.get(i)) {
                        return true
                    }
                }

                return false
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(c)
                for var i: usize = 0; i < f->params.size(); ++i {
                    if Speller::mentions_assoc(*f->params.get(i)) {
                        return true
                    }
                }

                return Speller::mentions_assoc(f->return_type)
            } default {
                return false
            }
        }
    }

    /// `t` names an interface record anywhere inside it: the `Self` of a
    /// requirement's signature (`-> Self?` is `Null<Self>`). Only a witness
    /// spells it, with the conforming type in its place.
    static fn mentions_iface_self(t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        match c->kind {
            case TypeKind::QualifiedType {
                return Speller::mentions_iface_self(
                    cast<QualifiedType>(c)->inner,
                )
            } case TypeKind::PointerType {
                return Speller::mentions_iface_self(
                    cast<PointerType>(c)->pointee,
                )
            } case TypeKind::NullableType {
                return Speller::mentions_iface_self(
                    cast<NullableType>(c)->inner,
                )
            } case TypeKind::FixedArrayType {
                return Speller::mentions_iface_self(
                    cast<FixedArrayType>(c)->element,
                )
            } case TypeKind::CXXLValueRefType {
                return Speller::mentions_iface_self(
                    cast<CXXLValueRefType>(c)->referee,
                )
            } case TypeKind::CXXRValueRefType {
                return Speller::mentions_iface_self(
                    cast<CXXRValueRefType>(c)->referee,
                )
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                if r->decl != &null && isa_and_present<Declarations::InterfaceDecl>(r->decl) {
                    return true
                }

                for var i: usize = 0; i < r->args.size(); ++i {
                    if Speller::mentions_iface_self(*r->args.get(i)) {
                        return true
                    }
                }

                return false
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(c)
                for var i: usize = 0; i < f->params.size(); ++i {
                    if Speller::mentions_iface_self(*f->params.get(i)) {
                        return true
                    }
                }

                return Speller::mentions_iface_self(f->return_type)
            } default {
                return false
            }
        }
    }

    /// The text of dependent_member_type from an already-spelled qualifier.
    /// `q` may itself be a dependent member (`Outer<T>::Inner::Deep`): its
    /// own `typename` goes, only the whole name takes one.
    static fn _member_type(const q:     string,
                           dependent:   bool,
                           const leaf:  string,
                           const targs: string) -> string {
        var nq = Speller::_as_qualifier(q)
        if !dependent {
            return nq + "::" + leaf + targs
        }

        if targs.size() == 0 {
            return "typename " + nq + "::" + leaf
        }

        return "typename " + nq + "::template " + leaf + targs
    }

    /// `T(tag, <lambda>() -> P { return {`, the head of the lambda form of
    /// a variant's construction: the payload P is the lambda's prvalue, so
    /// the union member is built straight from it and nothing asks P (or an
    /// array field of it) to be copied or moved. noexcept unless -funwind,
    /// as the constructor it is passed to is (InterfaceEmitter::
    /// _adt_noexcept). `[&]` reaches the fields' locals; a global's
    /// initializer (`ns_init`) has none to capture and no capture-default is
    /// allowed there, so it gets `[]`. The caller writes the payload's
    /// fields and closes with `}; })`.
    fn payload_lambda_head(self,
                           const t:    string,
                           const tag:  string,
                           const pt:   string,
                           ns_init:    bool = false,
                           always_inl: bool = false) -> string {
        var nx  = if (self._cg->opts.unwind) => ("") else => "noexcept "
        var cap = if (ns_init) => ("[]") else => "[&]"
        var inl = if (always_inl) => (LowerTargets::attr_always_inline()) else => ""
        return t.copy() + "(" + tag + ", " + cap + "() " + inl + nx + "-> " + pt + " { return {"
    }

    /// `t` spelled to stand before `::` (a nested-name-specifier). A
    /// dependent member type's leading `typename` is dropped there: C++
    /// takes it only on a whole type name, and `typename Q::Inner::sz()`
    /// names `sz` as a type. A `template` inside it stays.
    fn qualifier(self, t: *Type?, subst: *InstanceEntry? = null, scope: *Decl? = null) -> string {
        return Speller::_as_qualifier(self._type(t, subst, scope))
    }

    /// Already-spelled type `q` with a leading `typename ` dropped.
    static fn _as_qualifier(const q: string) -> string {
        if q.starts_with("typename ") {
            return q[9..q.size()].copy()
        }

        return q.copy()
    }

    /// `d`'s C++ template parameters: an extension member's extension's,
    /// then its own. One list; a non-member function takes one.
    static fn template_params(d: *Decl?) -> [*Declarations::GenericParamDecl] {
        var out: [*Declarations::GenericParamDecl]
        var *ext? = DeclFacts::decl_extension_of(d)
        if ext != &null {
            var eps = DeclFacts::decl_generic_params(ext)

            for var i: usize = 0; i < eps.size(); ++i {
                out.push(eps[i])
            }
        }

        var gps = DeclFacts::decl_generic_params(d)
        for var i: usize = 0; i < gps.size(); ++i {
            out.push(gps[i])
        }

        return out
    }

    /// The instance argument `g` stands for in `subst`, or null. Keyed on
    /// the GenericParamDecl's identity in the primary's template_params, so
    /// an extension's T, a member's own U and a default thunk's borrowed
    /// list (the callee's GenericParamDecls) all resolve the same way.
    /// A pack parameter's elements under `subst`, appended to `out`: every
    /// instance argument from the pack's position on (InstanceEntry::args
    /// keeps packs flat, so the pack is the tail). False when `subst` does
    /// not bind `g`.
    fn subst_pack(self,
                  g:          *GenericParamType?,
                  subst:      *InstanceEntry?,
                  @inout out: [*Type]) -> bool {
        if g == &null || g->owner == &null || subst == &null || !g->is_pack {
            return false
        }

        var own = DeclFacts::decl_generic_params(Speller::rep(g->owner))
        var idx = (g->param_index as usize)
        if idx >= own.size() {
            return false
        }

        var *gp = own[idx]
        var tps = Speller::template_params(Speller::rep(subst->primary))
        for var k: usize = 0; k < tps.size(); ++k {
            if tps[k] != gp {
                continue
            }

            for var j: usize = k; j < subst->args.size(); ++j {
                out.push(subst->args[j])
            }

            return true
        }

        return false
    }

    fn subst_for(self, g: *GenericParamType?, subst: *InstanceEntry?) -> *Type? {
        if g == &null || g->owner == &null || subst == &null {
            return &null
        }

        var own = DeclFacts::decl_generic_params(Speller::rep(g->owner))
        var idx = (g->param_index as usize)
        if idx >= own.size() {
            return &null
        }

        var *gp = own[idx]
        var tps = Speller::template_params(Speller::rep(subst->primary))
        for var k: usize = 0; k < tps.size(); ++k {
            if tps[k] != gp {
                continue
            }

            if k >= subst->args.size() {
                kairo::std::ice_fail(
                    "CXXSpell: instance args shorter than the primary's template parameters",
                )
            }

            return subst->args[k]
        }

        return &null
    }

    /// An extension member's receiver parameter, unnamed: `[const ]X*`, or
    /// `[const ]X&` for an operator ([over.oper]/7 wants a class type).
    fn ext_receiver(self,
                    f:     *Declarations::FunctionDecl,
                    x:     *Declarations::ExtensionDecl,
                    subst: *InstanceEntry? = null) -> string {
        var s = ""
        if f->is_const() {
            s += "const "
        }

        // A C array's declarator wraps the name (`int (*self)[2]`), and every
        // caller appends the name after this text (`extend [i32; 2]`).
        s += self.type_specifier(x->target, subst)
        s += if (f->is_operator) => ("&") else => "*"
        return s
    }
}
