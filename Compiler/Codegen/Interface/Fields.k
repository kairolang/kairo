/// --- The Kairo Project ------------------- Codegen/Interface/Fields.k --- ///
///
///   InterfaceEmitter, part: fields. A field's default member initializer,
///   the slot declarations of a constructor that initializes const fields in
///   place (EmitIR.k's header has the shape), and static fields, defined after
///   the outermost record as inline variables.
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

import AST::DeclFacts
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_ATOMIC,
    RecordType,
    builtin_info,
    canon_quals,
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
    NullableType,
    PointerType,
}
import AST::ZeroSized::{
    ZstFieldForm,
    zst_field_form,
}
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Plan::EmitPlan::PlanTier
import Codegen::Spell::Spell::Speller
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The call of the default thunk `fn_name`, deferred when `open` (_later_open)
/// is not empty.
priv fn _thunk_value(const fn_name: string, const open: string) -> string {
    var call = fn_name.copy() + "()"
    return if (open.size() > 0) => (open.copy() + call + "; }}") else => call
}

extend InterfaceEmitter {
    /// A field's C++ default member initializer, from what
    /// FieldInitLowering made of its Kairo one: a constant as it is, or a
    /// call of the member function holding the expression, named by leaf (a
    /// default member initializer sees the whole class, that member's later
    /// declaration included). Either way the text names nothing outside the
    /// record, so the class stays a pure function of the decl.
    prot fn _field_default(self, f: *Declarations::FieldDecl) -> string {
        var v = self._field_default_value(f, "")
        return if (v.size() > 0) => (" = " + v) else => ""
    }

    /// _field_default's expression, without the `=`; "" for none. With
    /// `open` (_later_open) each computed value in it is deferred.
    prot fn _field_default_value(self, f: *Declarations::FieldDecl, const open: string) -> string {
        var folded = self._spell->field_const_default(f)
        if folded.size() > 0 {
            return folded
        }

        match f->init_fold {
            case Declarations::FieldFold::Thunk {
                return _thunk_value(self._spell->leaf(f->init_thunk), open)
            }

            // An array, leaf element by leaf element (FieldInitLowering,
            // Arrays), braced per dimension of the field's type.
            case Declarations::FieldFold::Elems {
                var *at? = canon_unqual(unwrap!(f->type_)->canonical)
                // A length that is a value parameter is not known here: the
                // flat list, which C++ brace elision reads row-major.
                if Speller::param_extent(at) {
                    var flat = "{"
                    for var i: usize = 0; i < f->init_elems.size(); ++i {
                        if i > 0 {
                            flat += ", "
                        }

                        flat += _thunk_value(
                            self._spell->leaf(f->init_elems[i]),
                            open,
                        )
                    }

                    return flat + "}"
                }

                var next: usize = 0
                var s           = self._elems_braced(f, at, &next, open)
                if next != f->init_elems.size() {
                    self._ice(
                        f->name.range,
                        "InterfaceEmitter: an array field's element thunks do not fill its type",
                    )
                }

                return s
            } default {
                0
            }
        }

        // any field whose init is still here never went through
        // FieldInitLowering: the one kind it leaves is an eval array field,
        // which FeatureGateCheck rejects first, so this is a sema hole (the
        // field's TU stopped before lowering, or a check missed the init)
        if f->init != &null {
            self._ice(
                f->name.range,
                "InterfaceEmitter: a field's initializer reached codegen unlowered; FieldInitLowering lowers every one but an eval array field's, which FeatureGateCheck rejects",
            )
        }

        return ""
    }

    /// What follows a field's declarator in a struct or a class (`plain`)
    /// or an ADT payload or a union: its default member initializer
    /// (_field_default), else `{}` for a field zeroed by default, else
    /// `= T()` for a member of an imported aggregate whose default is
    /// explicit, which `{}` would copy-list-initialize (EmitIR::_var_init
    /// builds a local of it the same way). "" for none.
    ///
    /// A zero-sized field in its member wrapper takes a computed default
    /// deferred (_later_open): the wrapper builds the value in place, where
    /// one already built would be copied into it.
    prot fn _member_default(self, f: *Declarations::FieldDecl, d: *Decl, plain: bool) -> string {
        if plain
            && self._field_default_value(f, "").size() == 0
            && DeclFacts::field_zero_by_default(f) {
            return "{}"
        }

        var open = ""
        if plain && zst_field_form(f) == ZstFieldForm::Wrapped {
            open = self._later_open(f->type_, d)
        }

        var v = self._member_default_value(f, d, plain, open)
        return if (v.size() > 0) => (" = " + v) else => ""
    }

    /// `::__kairo_later{[&]() -> T { return `, closed by _thunk_value: a
    /// value of type `t`, or of array `t`'s leaf, in a default of a member
    /// of `d`, evaluated where the member builds it.
    priv fn _later_open(self, t: *Type?, d: *Decl) -> string {
        var ty: *Type? = t
        var *a? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(unwrap!(t)->canonical),
        )

        while a != &null {
            ty = a->element
            a  = dyn_cast_if_present<FixedArrayType>(canon_unqual(ty))
        }

        return "::" + LowerTargets::later() + "{" + LowerTargets::value_closure(
            "[&]",
            self._cg->opts.unwind,
            self._spell->value_decl(ty, "", &null, d),
        )
    }

    /// The value _member_default initializes `f` from with `=`: its
    /// default, else for a member of an imported aggregate whose default
    /// is explicit `T()`; "" for neither (zeroed by `{}`, or default-built).
    priv fn _member_default_value(self,
                                  f:          *Declarations::FieldDecl,
                                  d:          *Decl,
                                  plain:      bool,
                                  const open: string) -> string {
        var v = self._field_default_value(f, open)
        if v.size() == 0 && plain && DeclFacts::field_list_init_refused(f) {
            v = self._spell->value_init(f->type_, &null, d)
        }

        return v
    }

    /// # The memberwise constructor

    /// `f"{v}"` on a struct with no `repr()` and no `op as` string prints
    /// its fields, `Name { a: 1, b: x }` in declared order, each as its own
    /// hole would print in its `?` form (FormatRule::prints_fields): this member template,
    /// LowerTargets::fmt_fields, called by fmt_dyn's row with the helper
    /// that puts (LowerTargets::fmt_field_put). A template, so a struct no
    /// hole prints costs nothing, and the put needs no declaration here. A
    /// field with no name (an anonymous union) leaves it out: such a struct
    /// prints its address. A field printed by its address shows the name a
    /// hole of the program has for its type, else the type as written, a
    /// pointer's pointee, an array's element, the `T` of a `T?`. The name of
    /// a builtin that is not `const` is final (LowerTargets::fmt_dyn). A `T?`
    /// prints its value or `null` and a fixed array its elements, through
    /// fmt_dyn's rows, so a generic body's hole prints what a concrete one
    /// does.
    /// No constraint does that instead: a C++17 includer reads this too.
    prot fn _fmt_fields(self, d: *Decl, at: SourceRange) {
        var *sd  = cast<Declarations::StructDecl>(d)
        var ctx  = self._cg->ctx
        var text = ctx->get_spelling(sd->name) + " {"
        var body = ""
        var n    = 0
        for var i: usize = 0; i < sd->fields.size(); ++i {
            var *f = sd->fields[i]
            if is_null_addr(f) || f->is_static() || f->type_ == &null {
                continue
            }

            if f->name.kind != TokenKind::LitIdentifier {
                return
            }

            var leaf = self._spell->field_ref("this->", f)
            text += if (n == 0) => (" ") else => ", "
            text += ctx->get_spelling(f->name) + ": "
            body += _fmt_text_call(text)
            text = ""
            // a `T?` prints its value and an array its elements, one by one:
            // the name is of what prints
            var ty: *Type = unwrap!(f->type_)
            while true {
                var *nt? = dyn_cast_if_present<NullableType>(ty)
                var *fa? = dyn_cast_if_present<FixedArrayType>(ty)
                if nt != &null {
                    ty = nt->inner
                } else if fa != &null {
                    ty = fa->element
                } else {
                    break
                }
            }

            // an atomic field's value, loaded; the put takes no place
            var *c? = unwrap!(f->type_)->canonical
            if ((canon_quals(c) | Speller::array_quals(c)) & QUAL_ATOMIC) != 0 {
                leaf = "::" + LowerTargets::atomic_values() + "(" + leaf + ").v"
            }

            var *pt? = dyn_cast_if_present<PointerType>(ty)
            if pt != &null {
                ty = pt->pointee
            }

            // `*usize` and `*u64` can be one C++ type: the name a hole has
            // for the other one would replace this field's
            var tn  = ctx->get_spelling(ty->range)
            var *b? = dyn_cast_if_present<BuiltinType>(ty->canonical)
            var len = if (b == &null || tn != builtin_info(b->builtin)->spelling) => (tn.size())
                      else => 0
            body += "__kairo_p.value(__kairo_b, " + leaf + ", " + Speller::c_string(
                tn,
            ) + f", {len}); "
            n += 1
        }

        text += if (n == 0) => ("}") else => " }"
        body += _fmt_text_call(text)
        self._cg->out()->spell(
            at,
            "template <class __kairo_B, class __kairo_P> void " + LowerTargets::fmt_fields() + "(__kairo_B& __kairo_b, __kairo_P __kairo_p) const { " + body + "}",
        )
    }

    /// `f"{v}"` on a tuple prints its elements, `(1, "x")`: this function
    /// template, named as the member of a struct is (LowerTargets::fmt_fields)
    /// and written after the record of arity N. fmt_dyn's row finds it by ADL
    /// and its helper (LowerTargets::fmt_field_put) writes the text, so a
    /// record costs one line and a tuple no hole prints costs no code
    prot fn _fmt_tuple(self, sd: *Declarations::StructDecl, at: SourceRange) {
        var head = "template <class __kairo_B, class __kairo_P"
        var args = ""
        var vals = ""
        for var i: usize = 0; i < sd->fields.size(); ++i {
            var t = self._spell->tparam_name(sd->generic_params[i], sd)
            head += ", class " + t
            args += (if (i == 0) => ("") else => ", ") + t
            vals += ", " + self._spell->field_ref("__kairo_v.", sd->fields[i])
        }

        self._cg->out()->spell(
            at,
            head + "> void " + LowerTargets::fmt_fields() + "(const " + self._spell->leaf(
                sd,
            ) + "<" + args + ">& __kairo_v, __kairo_B& __kairo_b, __kairo_P __kairo_p) { __kairo_p.tuple(__kairo_b" + vals + "); }",
        )
    }

    /// The hidden constructor braces build struct `d` through when it
    /// declares a constructor, which makes its C++ class no aggregate. It
    /// takes the tag, then one value per slot (Speller::memberwise_slots)
    /// in the order the struct stores its fields, and builds each field
    /// from its value with no user code run: a slot whose value is the tag
    /// takes the field's default (the member's own default member
    /// initializer, which a constructor naming the member skips), one
    /// whose value is the zero tag is value-initialized, one whose value is
    /// deferred (UnaryOperatorExpr::deferred) evaluates it here, any other
    /// is built from the value. Each member is initialized from a prvalue of
    /// its type, so it is built where it is; a zero-sized member's wrapper
    /// takes the closure that makes the prvalue and calls it. Public, and
    /// the same text in every TU. A class that can be a generic value argument
    /// has it too (_is_eval_value), one value per base before the fields'.
    ///
    /// An array field whose length is a value parameter has no fixed number of
    /// leaves: its slot takes them as one value (LowerTargets::
    /// memberwise_elems), and the constructor delegates to one that also has
    /// an index pack per such field.
    ///
    ///   struct __kairo_mw {}; struct __kairo_mz {};
    ///   template <class __kairo_m0> constexpr P(__kairo_mw, __kairo_m0&& __kairo_v0) noexcept
    ///       : x([&]<class __kairo_t = signed int>() -> __kairo_t {
    ///             if constexpr (__is_same(__remove_cvref(__kairo_m0), __kairo_mw)) { return 7; }
    ///             else if constexpr (...__kairo_mz...) { return __kairo_t(); }
    ///             else { return ::__kairo_now(static_cast<__kairo_m0&&>(__kairo_v0)); } }()) {}
    ///
    /// One declaration of several (Speller::slots_named) is also built by
    /// field name: a generic body cannot know which declaration serves the
    /// instance, nor so the order of its slots. An enumerator says where
    /// each field's slots start here, and a second constructor hands every
    /// slot its value, the tag where the list has none.
    ///
    ///   enum __kairo_own : size_t { __kairo_at_x = 0 };
    ///   template <class... A> constexpr explicit P(::__kairo_named<A...>&& s) noexcept
    ///       : P(__kairo_mw{}, ::__kairo_named_to<signed int>(::__kairo_named_slot<0, __kairo_mw>(&s))) {}
    prot fn _memberwise_ctor(self, d: *Decl, at: SourceRange) {
        var mw        = LowerTargets::memberwise_tag()
        var mz        = LowerTargets::memberwise_zero()
        var hd        = ""
        var ps        = ""
        var ini       = ""
        var given     = ""
        var k:    u64 = 0
        // A class's bases lead, each copied from its value. Only a generic
        // value argument has a value per base, and such a class declares a
        // constructor: braces name fields alone, so a base of theirs takes
        // its default, spelled where C++ has none.
        var ctor  = self._spell->declares_ctor(d)
        var bases = DeclFacts::decl_bases(d)
        for var i: usize = 0; i < bases.size() && isa<Declarations::ClassDecl>(d); ++i {
            var *e = bases.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            if !ctor {
                if DeclFacts::type_keeps_unset(e->base) {
                    ini += (if (ini.size() == 0) => (" : ") else => ", ") + self._spell->_type(
                        e->base,
                        &null,
                        d,
                    ) + "(" + self._spell->value_init(e->base, &null, d) + ")"
                }

                continue
            }

            hd += (if (k == 0) => ("template <class ") else => ", class ") + f"__kairo_m{k}"
            ps += f", __kairo_m{k}&& __kairo_v{k}"
            ini += (if (k == 0) => (" : ") else => ", ") + self._spell->_type(
                e->base,
            )

            ini += f"(static_cast<__kairo_m{k}&&>(__kairo_v{k}))"
            given += ", ::" + LowerTargets::memberwise_slot() + f"<{k}, " + mw + ">(" + LowerTargets::address_of(
                "__kairo_s",
            ) + ")"
            k += 1
        }

        // For the fields of param_array_field: the functors, the packs, the
        // parameters that deduce them and the arguments that make them.
        var sz     = LowerTargets::cxx_size_t()
        var picks  = ""
        var packs  = ""
        var seqs   = ""
        var made   = ""
        var at_of  = ""
        var fields = DeclFacts::decl_stored_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            var n  = Speller::memberwise_slots(f)
            if n == 0 {
                continue
            }

            at_of += (if (at_of.size() == 0) => ("") else => ", ") + LowerTargets::memberwise_at(
                self._spell->leaf(f),
                Speller::slot_shape(f),
            ) + f" = {k}"

            var leaf: *Type? = canon_unqual(unwrap!(f->type_)->canonical)
            var arr          = isa_and_present<FixedArrayType>(leaf)
            var len          = ""
            while isa_and_present<FixedArrayType>(leaf) {
                var *fa = cast<FixedArrayType>(unwrap!(leaf))
                len += (if (len.size() == 0) => ("(") else => " * (") + self._spell->array_extent(
                    fa,
                ) + ")"

                leaf = canon_unqual(fa->element)
            }

            var lt = if (arr) => (self._spell->_type(leaf, &null, d))
                     else => self._spell->value_decl(f->type_, "", &null, d)
            var dflt = if (arr) => ("") else => self._member_default_value(f, d, true, "")
            // a record that keeps a part unset has no default constructor
            var zero = "return __kairo_t();"
            if DeclFacts::type_keeps_unset(leaf) {
                zero = "return " + self._spell->value_init(leaf, &null, d) + ";"
            } else if f->is_const()
                && isa_and_present<RecordType>(leaf)
                && !DeclFacts::list_init_refused(leaf) {
                // nor has an aggregate with a const number, which braces build
                zero = "return __kairo_t{};"
            }

            // the wrapper evaluates the slot itself, at its value's address
            var wrapped = zst_field_form(f) == ZstFieldForm::Wrapped
            for var j: u64 = 0; j < n; ++j {
                var slot = if (arr
                               && !wrapped
                               && !Speller::param_array_field(
                                   f,
                               )) => ("::" + LowerTargets::memberwise_elem() + f"<{k}, {k + j}, " + mw + ">(" + LowerTargets::address_of(
                               "__kairo_s",
                           ) + f", {j})")
                           else => "::" + LowerTargets::memberwise_slot() + f"<{k + j}, " + mw + ">(" + LowerTargets::address_of(
                               "__kairo_s",
                           ) + ")"
                given += ", " + (if (wrapped || Speller::param_array_field(f)) => (slot)
                                 else => "::" + LowerTargets::memberwise_to() + "<" + lt + ">(" + slot + ")")
            }

            if Speller::param_array_field(f) {
                var ix = f"__kairo_i{k}"
                var pk = LowerTargets::memberwise_pick(k)
                var el = pk.copy() + "<" + lt + f", __remove_cvref(__kairo_m{k})>" + "{" + f"__kairo_v{k}, {ix}" + "}"
                el = if (wrapped) => ("::" + LowerTargets::later() + "(" + el + ")")
                     else => el + "()"
                hd += (if (k == 0) => ("template <class ") else => ", class ") + f"__kairo_m{k}"
                ps += f", __kairo_m{k}&& __kairo_v{k}"
                packs += ", " + sz + "... " + ix
                seqs += ", " + LowerTargets::memberwise_index() + "<" + sz + ", " + ix + "...>"
                made += ", " + LowerTargets::make_index_seq() + "<" + LowerTargets::memberwise_index() + ", " + sz + ", " + len + ">{}"
                // no initializer fills such an array, so its default is the zero
                picks += "template <class __kairo_t, class __kairo_m> struct " + pk + " { __kairo_m& v; " + sz + " i; constexpr __kairo_t operator()() const { if constexpr (__is_same(__kairo_m, " + mw + ") || __is_same(__kairo_m, " + mz + ")) { " + zero + " } else { return static_cast<__kairo_t&&>(v.v[i]); } } }; "
                ini += (if (ini.size() == 0) => (" : ") else => ", ") + self._spell->leaf(
                    f,
                ) + "{" + el + "...}"
                k += 1
                continue
            }

            // how many leaves each inner array has: a C++ unit's flags may ask for its
            // braces, and the text is the same in every unit
            var inner: [u64]
            var left         = n
            var *part? = dyn_cast_if_present<FixedArrayType>(
                canon_unqual(unwrap!(f->type_)->canonical),
            )

            while part != &null && !wrapped {
                left = left / (part->size_bits as u64)
                part = dyn_cast_if_present<FixedArrayType>(
                    canon_unqual(part->element),
                )

                if part != &null {
                    inner.push(left)
                }
            }

            var vals = ""
            for var j: u64 = 0; j < n; ++j {
                var m = f"__kairo_m{k}"
                var v = f"__kairo_v{k}"
                hd += if (k == 0) => ("template <class ") else => ", class "
                hd += m
                ps += ", " + m + "&& " + v
                // The field's own default for this slot: an array's leaf
                // from its element thunk, a constant or a thunk as the
                // member's initializer has it, else a value-initialized one.
                var own = zero.copy()
                if arr
                    && f->init_fold == Declarations::FieldFold::Elems
                    && (j as usize) < f->init_elems.size() {
                    own = "return " + self._spell->leaf(
                        f->init_elems[j as usize],
                    ) + "();"
                } else if dflt.size() > 0 {
                    own = "return " + dflt + ";"
                }

                // A template lambda: its type `__kairo_t` is dependent, so a branch
                // not taken is never checked (a field type with no default),
                // and `__kairo_t()` is one word where `signed int()` is two.
                var pick = "[&]<class __kairo_t = " + lt + ">() -> __kairo_t { if constexpr (__is_same(__remove_cvref(" + m + "), " + mw + ")) { " + own + " } else if constexpr (__is_same(__remove_cvref(" + m + "), " + mz + ")) { " + zero + " } else { return ::" + LowerTargets::later_now() + "(static_cast<" + m + "&&>(" + v + ")); } }"
                pick = if (wrapped) => ("::" + LowerTargets::later() + "{" + pick + "}")
                       else => pick + "()"
                vals += if (j == 0) => ("") else => ", "
                for of in inner {
                    vals += if (j % of == 0) => ("{") else => ""
                }

                vals += pick
                for of in inner {
                    vals += if ((j + 1) % of == 0) => ("}") else => ""
                }

                k += 1
            }

            ini += if (ini.size() == 0) => (" : ") else => ", "
            ini += self._spell->leaf(f)
            ini += if (arr) => ("{" + vals + "}") else => "(" + vals + ")"
        }

        var name = self._spell->leaf(d)
        var tags = "struct " + mw + " {}; struct " + mz + " {}; "
        if packs.size() > 0 {
            var fwd = ""
            for var i: u64 = 0; i < k; ++i {
                fwd += f", static_cast<__kairo_m{i}&&>(__kairo_v{i})"
            }

            tags += "template <class __kairo_t, __kairo_t...> struct " + LowerTargets::memberwise_index() + " {}; "
            tags += "template <class __kairo_t, " + sz + " __kairo_n> struct " + LowerTargets::memberwise_elems() + " { __kairo_t v[__kairo_n]; }; "
            tags += picks
            tags += hd.copy() + packs + "> constexpr " + name + "(" + mw + ps + seqs + ") noexcept" + ini + " {} "
            ini = " : " + name + "(" + mw + "{}" + fwd + made + ")"
        }

        if k > 0 {
            hd += "> "
        }

        self._cg->out()->spell(
            at,
            tags + hd + "constexpr " + name + "(" + mw + ps + ") noexcept" + ini + " {}",
        )

        if !Speller::slots_named(d, self._cg->instances) {
            return
        }

        var who = if (given.size() == 0) => ("") else => " __kairo_s"
        var by = "enum " + LowerTargets::memberwise_own() + " : " + sz + " { " + at_of + " };"
        by += " template <class... __kairo_a> constexpr explicit " + name.copy() + "(::" + LowerTargets::memberwise_named() + "<__kairo_a...>&&" + who + ") noexcept : " + name + "(" + mw + "{}" + given
        self._cg->out()->spell(at, by + ") {}")
    }

    /// # A record that leaves a field unset

    /// A record that declares no constructor and leaves a field unset
    /// (DeclFacts::record_keeps_unset) has no default constructor, so C++
    /// cannot build one with a safe pointer null. Two public constructors
    /// stand instead. The reserved one takes only the tag: Kairo code
    /// builds `var r: R` and `R()` through it, and the parts it leaves
    /// unset are what delayed init follows (a field value-initialized, a
    /// record field or base through its own reserved one). The other takes
    /// every part that may stay unset, each such base whole and then each
    /// such field in storage order: what C++ builds one with.
    ///
    ///   struct __kairo_unset { explicit __kairo_unset() = default; };
    ///   explicit R(__kairo_unset) : B(typename B::__kairo_unset{}), ok{}, in(I(typename I::__kairo_unset{})) {}
    ///   R(B __kairo_b0, bool ok, I in) : B(static_cast<B&&>(__kairo_b0)), ok(static_cast<decltype(ok)&&>(ok)), in(...) {}
    ///
    /// An array field is taken by reference and copied element by element.
    prot fn _unset_ctors(self, d: *Decl, at: SourceRange) {
        var tag  = LowerTargets::unset_ctor_tag()
        var name = self._spell->leaf(d)
        var rini = ""
        var ps   = ""
        var aini = ""
        var np   = 0 as usize
        var all  = true
        var bs   = DeclFacts::decl_bases(d)
        for var i: usize = 0; i < bs.size(); ++i {
            var *bt? = bs[i].base
            if bt == &null || !DeclFacts::type_keeps_unset(bt) {
                continue
            }

            var bty = self._spell->_type(bt, &null, d)
            var pn  = f"__kairo_b{i}"
            rini += if (rini.size() == 0) => (" : ") else => ", "
            rini += bty.copy() + "(" + self._spell->value_init(bt, &null, d) + ")"
            ps += if (ps.size() == 0) => ("") else => ", "
            ps += bty.copy() + " " + pn
            aini += if (aini.size() == 0) => (" : ") else => ", "
            aini += bty.copy() + "(static_cast<" + bty + "&&>(" + pn + "))"
            np += 1
        }

        var bare_const = false
        var fields     = DeclFacts::decl_stored_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            bare_const = bare_const
                || !is_null_addr(f) && f->is_const() && !DeclFacts::field_has_init(f)
            if is_null_addr(f) || !DeclFacts::field_stays_unset(f) {
                continue
            }

            var lf  = self._spell->leaf(f)
            var *c? = canon_unqual(unwrap!(f->type_)->canonical)
            var arr = isa_and_present<FixedArrayType>(c)
            rini += if (rini.size() == 0) => (" : ") else => ", "
            if DeclFacts::type_keeps_unset(f->type_) {
                var vi = self._spell->value_init(f->type_, &null, d)
                if !arr {
                    vi = "(" + vi + ")"
                }

                rini += lf.copy() + vi
            } else {
                rini += lf.copy() + "{}"
            }

            // shortcut: no C++ constructor takes an array whose length is a
            // value parameter, add one if such a field shows up
            if arr && Speller::param_extent(c) {
                all = false
            }

            ps += if (ps.size() == 0) => ("") else => ", "
            aini += if (aini.size() == 0) => (" : ") else => ", "
            if arr {
                ps += "decltype(" + name.copy() + "::" + lf + ") const& " + lf
                aini += lf.copy() + Speller::array_elems(c, lf, lf)
            } else {
                ps += self._spell->value_decl(f->type_, lf, &null, d)
                aini += lf.copy() + "(static_cast<decltype(" + lf + ")&&>(" + lf + "))"
            }

            np += 1
        }

        // In a class template both are member templates: the instance's
        // explicit instantiation (`template class X<A>;`) builds every
        // other member, and a field whose type is a parameter, which
        // neither names, would take `T m {}` at an argument with no default
        // (Speller::value_init builds that instance another way). So they are
        // beside a const field with no initializer: neither names it, and only
        // the memberwise constructor, which does, can build the record.
        var tpl = ""
        if DeclFacts::decl_is_generic(d) || DeclFacts::decl_in_generic_owner(d) || bare_const {
            tpl = "template <class = void> "
        }

        self._cg->out()->spell(
            at,
            "struct " + tag + " { explicit " + tag + "() = default; }; " + tpl.copy() + "explicit " + name + "(" + tag + ")" + rini + " {}",
        )

        if all && np > 0 {
            var head = if (np == 1) => ("explicit ") else => ""
            self._cg->out()->spell(
                at,
                tpl + head + name + "(" + ps + ")" + aini + " {}",
            )
        }
    }

    /// `{t0(), t1()}` for array type `at`, each leaf the next of `f`'s
    /// element thunks (row-major, FieldInitLowering), an inner array its own
    /// braces: `{{t0(), t1()}, {t2(), t3()}}`. Brace elision would accept
    /// the flat list too; the nesting says what the Kairo literal said.
    /// `open` as in _field_default_value.
    priv fn _elems_braced(self,
                          f:          *Declarations::FieldDecl,
                          at:         *Type?,
                          next:       *usize,
                          const open: string) -> string {
        var *a? = dyn_cast_if_present<FixedArrayType>(at)
        if a == &null {
            self._ice(
                f->name.range,
                "InterfaceEmitter: an element-lowered field whose type is no array",
            )

            return ""
        }

        var *el?  = canon_unqual(a->element)
        var inner = el != &null && isa<FixedArrayType>(el)
        var s     = "{"
        for var i: u64 = 0; i < (a->size_bits as u64); ++i {
            if i > 0 {
                s += ", "
            }

            if inner {
                s += self._elems_braced(f, el, next, open)
                continue
            }

            if *next >= f->init_elems.size() {
                self._ice(
                    f->name.range,
                    "InterfaceEmitter: an array field has fewer element thunks than its type has elements",
                )

                return ""
            }

            s += _thunk_value(self._spell->leaf(f->init_elems[*next]), open)
            *next += 1
        }

        return s + "}"
    }

    /// # Const fields in a constructor

    /// True when some record the plan defines has a split constructor, or
    /// a body returns out of an expansion copy (EmitPlan::needs_ef_slot).
    priv fn _needs_ctor_slots(self) -> bool {
        if self._plan->needs_ef_slot {
            return true
        }

        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Definitions
                || e->scope != &null
                || e->witness != &null
                || e->eval_item != &null {
                continue
            }

            if self._has_split_ctor(e->decl) {
                return true
            }
        }

        return false
    }

    priv fn _has_split_ctor(self, d: *Decl?) -> bool {
        if d == &null || (!isa<Declarations::ClassDecl>(d)) && !isa<Declarations::StructDecl>(d) {
            return false
        }

        var methods = DeclFacts::decl_methods(d)
        for var i: usize = 0; i < methods.size(); ++i {
            if !is_null_addr(methods[i]) && methods[i]->ci_split > 0 {
                return true
            }
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if !is_null_addr(nd) && self._has_split_ctor(Speller::rep(nd)) {
                return true
            }
        }

        return false
    }

    /// `__kairo_lref<T>` is `T&` for every parameter spelling, `T&` and
    /// `T&&` included (reference collapsing), so the pre-function and the
    /// slot constructor take each parameter as the public one's lvalue.
    /// `__kairo_slot<T>` holds a T that does not exist until S_pre first
    /// assigns it: raw storage in a union, built in place through its box's
    /// own placement operator new (no <new>, as an ADT payload's), and
    /// destroyed only if it was built. It is never copied or moved: the
    /// slot record is a temporary the public constructor passes by
    /// reference. `init` is a first assignment (a const field, a local);
    /// `put` may be a later one (a `var` field written twice), so only it
    /// asks T for `operator=`. Both take a reference and build the value
    /// with one move or copy (`const T&` for an lvalue of a copyable type;
    /// a class template's member is instantiated only where called).
    /// `take()` hands the value to the field's initializer; for a T whose
    /// moved-from object need not be destroyed (`::__kairo_dm<T>`) it also
    /// leaves the slot unset, so the slot's destructor skips the husk.
    /// An eval constructor's slots live inside one constant evaluation,
    /// where C++23 allows no placement new (C++26 does) but does allow a
    /// transient `new`/`delete`: there (`if consteval`) the value is a heap
    /// box `__p`, which the slot's destructor frees before the evaluation
    /// ends. `init` frees the box it replaces: an atomic field is built again
    /// at each write, and a box left behind makes the object no constant.
    /// Every member reads the value through `__v()`, which picks the
    /// arm. The run-time arm is unchanged and never sees `__p`; clang emits
    /// no code for the compile-time one.
    priv fn _ctor_slot_helpers(self, header: bool) {
        var at = self._tu_at()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::ctor_slot_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::ctor_slot_guard(),
            )
        }

        self._cg->out()->spell(
            at,
            "template <class T> using " + LowerTargets::lref() + " = T&;",
        )

        self._cg->out()->brk()
        var sl = LowerTargets::ctor_slot()
        var sz = builtin_info(BuiltinKind::USize)->cxx.copy()
        var t  = "template <class T> struct " + sl + " {"
        t += " struct __b { T v; static void* operator new(" + sz + ", void* p) noexcept { return p; } };"
        t += " struct __h { T v; };"
        t += " union { __b b; };"
        t += " __h* __p = nullptr;"
        // The members EmitIR calls, one spelling each (LowerTargets).
        var st = LowerTargets::ctor_slot_set()
        var si = LowerTargets::ctor_slot_init()
        var dm = LowerTargets::dm_trait()
        t += " bool " + st + " = false;"
        t += " constexpr " + sl + "() noexcept {}"
        t += " " + sl + "(const " + sl + "&) = delete;"
        t += " " + sl + "& operator=(const " + sl + "&) = delete;"
        t += " constexpr ~" + sl + "() { if consteval { delete __p; } else { if (" + st + ") { b.~__b(); } } }"
        t += " constexpr T& __v() noexcept { if consteval { return __p->v; } else { return b.v; } }"
        var sp = LowerTargets::ctor_slot_put()
        t += " constexpr void " + si + "(T&& u) { if consteval { delete __p; __p = new __h{static_cast<T&&>(u)}; } else { new (static_cast<void*>(" + LowerTargets::address_of(
            "b",
        ) + ")) __b{static_cast<T&&>(u)}; } " + st + " = true; }"
        t += " constexpr void " + si + "(const T& u) { if consteval { delete __p; __p = new __h{u}; } else { new (static_cast<void*>(" + LowerTargets::address_of(
            "b",
        ) + ")) __b{u}; } " + st + " = true; }"
        t += " constexpr void " + sp + "(T&& u) { if (" + st + ") { __v() = static_cast<T&&>(u); } else { " + si + "(static_cast<T&&>(u)); } }"
        t += " constexpr void " + sp + "(const T& u) { if (" + st + ") { __v() = u; } else { " + si + "(u); } }"
        t += " constexpr T& " + LowerTargets::ctor_slot_get() + "() noexcept { return __v(); }"
        t += " constexpr T&& " + LowerTargets::ctor_slot_take() + "() noexcept { if (::" + dm + "<T>) { " + st + " = false; } return static_cast<T&&>(__v()); }"
        t += " };"
        self._cg->out()->spell(at, t)
        self._cg->out()->brk()
        // A prvalue handed to `init` / `put` (EmitIR::_slot_value): built in
        // place, as `T u = e` would be, in storage whose destructor runs
        // only for a type whose moved-from object must be destroyed. A
        // named union, since an aggregate's anonymous union with a
        // non-trivial member has a deleted destructor; constexpr
        // throughout, as an eval constructor's slots are.
        self._cg->out()->spell(
            at,
            "template <class T> struct " + LowerTargets::dm_temp() + " { struct __b { T v; }; union __u { __b b; constexpr ~__u() {} } s; constexpr ~" + LowerTargets::dm_temp() + "() { if (!::" + dm + "<T>) { s.b.~__b(); } } };",
        )

        self._cg->out()->brk()
        // An array field's slot. `init(T u)` would take a decayed pointer and
        // an array has no `=`, so this one builds its elements from the
        // array's, moved from a prvalue (a list literal) or copied from an
        // lvalue, or one at a time (`init_at`), and has no `put`:
        // CtorInitCheck allows one write. The field's mem-initializer reads
        // `take()[i]` per element (EmitIR). An element that is itself an array
        // is not built from one either, so `__mv` / `__cp` list the `__c`
        // innermost values (brace elision fills the inner arrays), each read
        // by `__at` in storage order.
        var a = "template <class T, " + sz + " N> struct " + sl + "<T[N]> {"
        a += " using __a = T[N];"
        a += " using __l = __remove_all_extents(T);"
        a += " static constexpr " + sz + " __c = sizeof(__a) / sizeof(__l);"
        a += " template <class A> static constexpr auto& __at(A& u, " + sz + " k) { if constexpr (__array_rank(A) == 1) { return u[k]; } else { return __at(u[k / (sizeof(u[0]) / sizeof(__l))], k % (sizeof(u[0]) / sizeof(__l))); } }"
        a += " template <class I, I... K> struct __q {};"
        a += " struct __b { T v[N]; static void* operator new(" + sz + ", void* p) noexcept { return p; } };"
        a += " struct __h { T v[N]; };"
        a += " union { __b b; };"
        a += " __h* __p = nullptr;"
        a += " bool " + st + " = false;"
        a += " constexpr " + sl + "() noexcept {}"
        a += " " + sl + "(const " + sl + "&) = delete;"
        a += " " + sl + "& operator=(const " + sl + "&) = delete;"
        a += " constexpr ~" + sl + "() { if consteval { delete __p; } else { if (" + st + ") { b.~__b(); } } }"
        a += " constexpr __a& __v() noexcept { if consteval { return __p->v; } else { return b.v; } }"
        a += " template <" + sz + "... K> constexpr void __mv(__a& u, __q<" + sz + ", K...>) { if consteval { __p = new __h{{static_cast<__l&&>(__at(u, K))...}}; } else { new (static_cast<void*>(" + LowerTargets::address_of(
            "b",
        ) + ")) __b{{static_cast<__l&&>(__at(u, K))...}}; } " + st + " = true; }"
        a += " template <" + sz + "... K> constexpr void __cp(const __a& u, __q<" + sz + ", K...>) { if consteval { __p = new __h{{__at(u, K)...}}; } else { new (static_cast<void*>(" + LowerTargets::address_of(
            "b",
        ) + ")) __b{{__at(u, K)...}}; } " + st + " = true; }"
        a += " constexpr void " + si + "(__a&& u) { __mv(u, " + LowerTargets::make_index_seq() + "<__q, " + sz + ", __c>{}); }"
        a += " constexpr void " + si + "(const __a& u) { __cp(u, " + LowerTargets::make_index_seq() + "<__q, " + sz + ", __c>{}); }"
        // Element by element (CtorInitCheck): each element is built once,
        // in place, in its own box (no <new>), and the array counts as built
        // when the last one is. A constructor never leaves S_pre with part of
        // it built (it cannot panic or return there, and every path builds
        // every element), so a partly built array is never destroyed.
        // At compile time an element has no box of its own to be built in:
        // the array is made whole first, which needs T's default (a T with
        // none cannot be built this way in a constant evaluation, and clang
        // says so where the evaluation stops).
        a += " struct __e { T v; static void* operator new(" + sz + ", void* p) noexcept { return p; } };"
        a += " " + sz + " __n = 0;"
        a += " constexpr void " + LowerTargets::ctor_slot_init_at() + "(" + sz + " k, T u) { if consteval { if constexpr (__is_constructible(__h)) { if (__p == nullptr) { __p = new __h{}; } __p->v[k] = static_cast<T&&>(u); } } else { new (static_cast<void*>(" + LowerTargets::address_of(
            "b.v[k]",
        ) + ")) __e{static_cast<T&&>(u)}; } if (++__n == N) { " + st + " = true; } }"
        a += " constexpr __a& " + LowerTargets::ctor_slot_get() + "() noexcept { return __v(); }"
        a += " constexpr __a&& " + LowerTargets::ctor_slot_take() + "() noexcept { return static_cast<__a&&>(__v()); }"
        a += " };"
        self._cg->out()->spell(at, a)
        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// `::__kairo_fn<R(A...)>`, the C++ type of a Kairo `fn(A) -> R` value
    /// (Speller, Compiler/Spec/Codegen.md#emitir Closures). Three words: the
    /// function every call goes through (`__c`), the closure's operations
    /// (`__t`), and one word of state (`__s`). One of:
    ///   - empty (a default-constructed `fn` local, constexpr): `__c` null;
    ///   - a plain function, held in `__s`: a named function, or a closure
    ///     that captures nothing (`+[](...){...}`). `__t` is null, or
    ///     `__flat` when the function is speculatable (the `__kairo_spec`
    ///     constructor, EmitIR::_fn_spec_value), which `is_spec()` reads.
    ///     The fact travels with every copy of the value, and a value made
    ///     any other way says no;
    ///   - a small closure, its captures held in `__s` itself:
    ///     `small([...](...){...})`. EmitIR picks this form for a closure
    ///     whose captures are scalars it never writes, so the lambda is not
    ///     `mutable` and a call can read the captures from a copy. One that
    ///     does not fit the word is copied to the heap, bit for bit;
    ///   - a heap lambda, its address in `__s`, with its copy and destroy
    ///     operations: any other closure that captures, adopted by
    ///     `own(new auto([...](...){...}))`. The lambda is built in its heap
    ///     slot from the prvalue (no temporary, so each captured copy is
    ///     made once and destroyed once).
    /// A call is one indirect call of `__c`, with no test of the kind: a
    /// plain function is reached through `__pcall`, which forwards to it.
    /// `__c` takes the arguments and then the state BY VALUE, so the `fn`
    /// value's own address never leaves the caller: a value the optimizer
    /// can see whole (a local, an array element) keeps its calls direct and
    /// inlinable. A scalar argument is passed as itself, in a register; any
    /// other as the reference the caller already holds, so no argument is
    /// copied or moved an extra time on the way through.
    /// The speculatable fact is in `__t`, not in a second forwarder: two
    /// forwarders with the same body may be folded into one by a linker's
    /// identical code folding (`--icf-mode all`), and every plain function
    /// would then read as speculatable.
    /// Copying copies the lambda (each copy keeps its own captured copies,
    /// as copying a C++ lambda does); a lambda with a move-only capture
    /// cannot be copied, and copying one traps. Converting to `R(*)(A...)`
    /// (a C callee's parameter, a C struct's field) yields the function,
    /// and traps on a capturing closure, which has none. No library header:
    /// `new`/`delete` of a lambda need none, and `__builtin_trap` and
    /// `__builtin_memcpy` are clang's.
    priv fn _fn_value_helper(self, header: bool) {
        var at = self._tu_at()
        var fv = LowerTargets::fn_value()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::fn_value_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::fn_value_guard(),
            )
        }

        self._cg->out()->spell(at, "template <class S> class " + fv + ";")
        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "struct " + LowerTargets::fn_value_spec() + " {};",
        )

        self._cg->out()->brk()
        // A raw `unsafe fn`: the plain function pointer, as one name.
        self._cg->out()->spell(
            at,
            "template <class S> using " + LowerTargets::raw_fn() + " = S*;",
        )

        self._cg->out()->brk()
        // The pointer a call is made through where it is not the pointer's own
        // type (EmitIR::_raw_call_open): a C record's field as a noexcept one,
        // a noexcept one as one that may throw. Deduced from the pointer,
        // whose type may be a C header's own spelling. A variadic type matches
        // no specialization and is called as it is. Always written: the
        // header guard is shared by headers built at different -O levels.
        var rt = LowerTargets::raw_call_type()
        self._cg->out()->spell(
            at,
            "template <class S> struct " + rt + " { using t = S; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class R, class... A> struct " + rt + "<R(A...)> { using t = R(A...) noexcept; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class R, class... A> struct " + rt + "<R(A...) noexcept> { using t = R(A...); };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class S> " + LowerTargets::attr_always_inline() + "inline typename " + rt + "<S>::t* " + LowerTargets::raw_call() + "(S* f) noexcept { return reinterpret_cast<typename " + rt + "<S>::t*>(f); }",
        )

        self._cg->out()->brk()
        // The call path is a Kairo frame: noexcept unless -funwind, as the
        // closures it holds are.
        var nx = (if (self._cg->opts.unwind) => ("") else => " noexcept")
        var t  = "template <class R, class... A> class " + fv + "<R(A...)> {"
        // The plain function it holds is a Kairo one (every Kairo function
        // is noexcept), so the pointer type says so: a call through it is
        // a call, not an invoke with a terminate landing pad.
        t += " using __ptr = R (*)(A...)" + nx + ";"
        if nx.size() > 0 {
            t += " using __xptr = R (*)(A...);"
        }

        // How the call path passes an argument: a scalar as itself, the rest
        // by reference. `__is_scalar` needs no complete type, so a `fn`
        // field naming its own record is laid out inside that record.
        t += " template <class T> struct __arg { using t = T&&; };"
        t += " template <class T> requires (__is_scalar(T)) struct __arg<T> { using t = T; };"
        // The state: a heap lambda's address, a function, or a small
        // closure's own bytes. One word with trivial copies, so it is
        // passed in a register.
        t += " struct __st { union { void* p; __ptr f;"
        if nx.size() > 0 {
            t += " __xptr x;"
        }

        t += " };"
        t += " constexpr __st() noexcept : p(nullptr) {}"
        t += " constexpr __st(__ptr g) noexcept : f(g) {} };"
        t += " using __inv = R (*)(typename __arg<A>::t..., __st)" + nx + ";"
        // copy builds a Kairo lambda, whose captures copy with Kairo
        // (noexcept) constructors. A throwing pointer would put a terminate
        // landing pad in every Kairo function that copies a `fn` value
        // (set_oom_handler); noexcept moves the one `new` can need into
        // __copy, out of line. Both null (__flat): nothing to copy or
        // destroy, the mark of a speculatable plain function.
        t += " struct __ops { void* (*copy)(const void*)" + nx + "; void (*drop)(void*) noexcept; };"
        t += " template <class F> static R __call(typename __arg<A>::t... a, __st s)" + nx + " { return (*static_cast<F*>(s.p))(static_cast<A&&>(a)...); }"
        t += " template <class F> static void* __copy(const void* o)" + nx + " {"
        t += " if constexpr (requires (const F& f) { F(f); }) { return new F(*static_cast<const F*>(o)); }"
        t += " else { " + LowerTargets::clang_trap() + "(); } }"
        t += " template <class F> static void __drop(void* o) noexcept { delete static_cast<F*>(o); }"
        t += " template <class F> static constexpr __ops __ops_of{&__copy<F>, &__drop<F>};"
        t += " static constexpr __ops __flat{nullptr, nullptr};"
        // A small closure is called on the bytes the call was handed, as a
        // const object: it writes none of its captures (EmitIR::
        // _closure_small), and a lambda that did would not compile here.
        t += " template <class F> static R __scall(typename __arg<A>::t... a, __st s)" + nx + " {"
        t += " alignas(F) unsigned char b[sizeof(F)]; __builtin_memcpy(b, " + LowerTargets::address_of(
            "s",
        ) + ", sizeof(F));"
        t += " return (*reinterpret_cast<const F*>(b))(static_cast<A&&>(a)...); }"
        t += " static R __pcall(typename __arg<A>::t... a, __st s)" + nx + " { return s.f(static_cast<A&&>(a)...); }"
        // A C++ function that may throw: __rcall is a noexcept frame
        // around a call C++ knows may throw, so clang gives it the
        // terminate landing pad. Held as the noexcept __ptr instead, the
        // call had none, and a throw unwound the Kairo frames above with
        // no cleanups (UB), or with no LSDA there, reached a C++ catch
        // past them.
        if nx.size() > 0 {
            t += " static R __rcall(typename __arg<A>::t... a, __st s) noexcept { return s.x(static_cast<A&&>(a)...); }"
        }

        t += " __inv __c = nullptr;"
        t += " const __ops* __t = nullptr;"
        t += " __st __s;"
        t += " public:"
        // constexpr, so a namespace-scope `fn` value initialized from a
        // function (or a captureless closure) is constant-initialized: no
        // constructor call at startup, and no static-init order hazard for
        // another TU's initializer that calls through it. The destructor
        // stays a runtime one (it may delete a heap lambda), so C++ still
        // registers it at exit; that is the only startup work left.
        t += " constexpr " + fv + "() noexcept {}"
        t += " constexpr " + fv + "(__ptr f) noexcept : __c(&__pcall), __s(f) {}"
        // A C++ function that is not noexcept (a host's `int f(int)`, kcc's
        // #include "x.k" callers) still becomes a `fn` value, called through
        // the __rcall thunk: a throw out of it ends in terminate at the `fn`
        // value's own noexcept frame, as at any Kairo frame (c-cpp-
        // exceptions.mdx). A template, so the exact-match constructor above
        // wins for every Kairo function.
        if nx.size() > 0 {
            t += " template <class = void> " + fv + "(R (*f)(A...)) noexcept : __c(&__rcall) { __s.x = f; }"
        }

        // constexpr, as the constructor above: the mark is the address of a
        // static, so a namespace-scope `fn` value stays constant-initialized.
        t += " constexpr " + fv + "(__ptr f, " + LowerTargets::fn_value_spec() + ") noexcept : __c(&__pcall), __t(" + LowerTargets::address_of(
            "__flat",
        ) + "), __s(f) {}"
        t += " constexpr bool " + LowerTargets::fn_value_is_spec() + "() const noexcept { return __t && !__t->drop; }"
        t += " template <class F> static " + fv + " " + LowerTargets::fn_value_own() + "(F* o) noexcept { " + fv + " r; r.__c = &__call<F>; r.__t = " + LowerTargets::address_of(
            "__ops_of<F>",
        ) + "; r.__s.p = o; return r; }"
        // Held in place when it fits the word, else on the heap: its
        // copies are bitwise either way, so which one is not observable.
        t += " template <class F> static " + fv + " " + LowerTargets::fn_value_small() + "(const F& f) noexcept {"
        t += " static_assert(__is_trivially_copyable(F) && __is_trivially_destructible(F));"
        t += " " + fv + " r;"
        t += " if constexpr (sizeof(F) <= sizeof(__st) && alignof(F) <= alignof(__st)) { __builtin_memcpy(static_cast<void*>(" + LowerTargets::address_of(
            "r.__s",
        ) + "), " + LowerTargets::address_of("f") + ", sizeof(F)); r.__c = &__scall<F>; }"
        t += " else { r.__c = &__call<F>; r.__t = " + LowerTargets::address_of(
            "__ops_of<F>",
        ) + "; r.__s.p = new F(f); }"
        t += " return r; }"
        // `__t` with no operations (__flat) is a plain function: its state
        // copies as its bits and is never destroyed.
        t += " " + fv + "(const " + fv + "& o)" + nx + " : __c(o.__c), __t(o.__t), __s(o.__s) { if (__t && __t->copy) { __s.p = __t->copy(o.__s.p); } }"
        // A heap lambda moves out and leaves the source empty; anything
        // else is its bits, and the source keeps them.
        t += " " + fv + "(" + fv + "&& o) noexcept : __c(o.__c), __t(o.__t), __s(o.__s) { if (o.__t && o.__t->drop) { o.__c = nullptr; o.__t = nullptr; } }"
        t += " " + fv + "& operator=(" + fv + " o) noexcept {"
        t += " __inv c = __c; const __ops* q = __t; __st s = __s;"
        t += " __c = o.__c; __t = o.__t; __s = o.__s; o.__c = c; o.__t = q; o.__s = s; return *this; }"
        t += " ~" + fv + "() { if (__t && __t->drop) { __t->drop(__s.p); } }"
        // Always inline: out of line it is a call to a wrapper before the
        // indirect call it exists to make. Inlined, the caller makes the
        // indirect call itself, and a `-> !` call site's unreachable
        // (EmitIR::_call) follows it rather than the wrapper's call, so the
        // wrapper's own return path is gone too.
        t += " " + LowerTargets::attr_always_inline() + "R operator()(A... a) const" + nx + " { return __c(static_cast<typename __arg<A>::t>(a)..., __s); }"
        // A held C++ function converts back to itself: whatever calls it
        // through the C pointer type is C++, not a noexcept Kairo frame.
        var raw_back = (if (nx.size() > 0) => (" if (__c == &__rcall) { return reinterpret_cast<__ptr>(__s.x); }")
                        else => "")
        t += " operator __ptr() const noexcept { if (__c == &__pcall) { return __s.f; }" + raw_back + " if (__c) { " + LowerTargets::clang_trap() + "(); } return nullptr; }"
        t += " };"
        self._cg->out()->spell(at, t)
        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// In the class, for split constructor `m` (FunctionDecl::ci_split):
    ///   struct __kairo_ciK;
    ///   auto __kairo_ctor_preK(__kairo_ciK&& __kairo_s, __kairo_lref<P> p...) -> __kairo_ciK&;
    ///   R(__kairo_ciK&& __kairo_s, __kairo_lref<P> p...);
    /// The pre-function is a member: it runs once the bases are built and
    /// reads their fields through `this`.
    /// The slot record is only declared: its members name the types of
    /// locals the class itself never needs complete, and it is defined
    /// beside the bodies (EmitIR::_split_ctor). The trailing return keeps a
    /// generic owner's out-of-line definition free of `typename`.
    prot fn _split_ctor_decls(self, m: *Declarations::FunctionDecl, owner: *Decl) {
        var at = self._at(m)
        var ci = LowerTargets::ctor_slots(m->ci_index)
        var sa = LowerTargets::ctor_slot_arg()
        var ps = self._lref_params(m, owner)
        // The halves run where the constructor runs: an eval one's at
        // compile time only, so they are `consteval` with it (Compiler/Spec/Eval.md#eval-fn),
        // and C++ wants every declaration to say so.
        var ce = (if (m->is_eval()) => ("consteval ")
                  else => (if (m->is_constexpr()) => ("constexpr ") else => ""))
        self._cg->out()->spell(at, "struct " + ci + ";")
        self._cg->out()->spell(
            at,
            ce.copy() + "auto " + LowerTargets::ctor_pre(
                m->ci_index,
            ) + "(" + ci + "&& " + sa + ps + ") -> " + ci + "&;",
        )

        self._cg->out()->spell(
            at,
            ce + self._spell->leaf(owner) + "(" + ci + "&& " + sa + ps + ");",
        )
    }

    /// `, __kairo_lref<P> p` per parameter but `self`, in order.
    priv fn _lref_params(self, m: *Declarations::FunctionDecl, owner: *Decl) -> string {
        var s = ""
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            s += ", ::" + LowerTargets::lref() + "<" + self._spell->param_type(
                p,
                &null,
                owner,
                m,
            ) + "> "
            s += self._spell->param_name(p, Speller::fid_of(m))
        }

        return s
    }

    /// The definitions of `d`'s static fields and of every nested record's,
    /// after `d`'s closing brace (file header, Static fields). `d` is the
    /// outermost record of a tier-1 entry; anything else has no statics.
    /// With `only_dynamic`, only the definitions the interface PCH leaves
    /// to the TU (_dynamic_static): a TU under the PCH writes those for
    /// each record whose definition the PCH holds (pch_static_owners).
    priv fn _static_defs(self, d: *Decl?, only_dynamic: bool = false) {
        if !self._has_statics(d) {
            return
        }

        var fields = DeclFacts::decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || !f->is_static() || f->is_anonymous_union {
                continue
            }

            var dynamic = self._dynamic_static(f, d)
            if (only_dynamic && !dynamic) || (self.pch_stream && dynamic) {
                continue
            }

            self._static_def(f, d)
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if is_null_addr(nd) {
                continue
            }

            if self._has_statics(nd) {
                self._static_defs(Speller::rep(nd), only_dynamic)
            }
        }
    }

    /// `d` or a record nested in it has a static the interface PCH leaves
    /// to the TU (_dynamic_static).
    priv fn _has_dynamic_statics(self, d: *Decl?) -> bool {
        if !self._has_statics(d) {
            return false
        }

        var fields = DeclFacts::decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if !is_null_addr(f)
                && f->is_static()
                && !f->is_anonymous_union
                && self._dynamic_static(f, d) {
                return true
            }
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if !is_null_addr(nd) && self._has_dynamic_statics(Speller::rep(nd)) {
                return true
            }
        }

        return false
    }

    /// A static definition clang emits in every TU that sees it, used or
    /// not: an inline variable with dynamic initialization (a thunk's call,
    /// element thunks, or `{}` of a record type) is "required" by
    /// ASTContext::DeclMustBeEmitted, so its guarded initializer, and the
    /// reference to the owner's thunk, land in that TU's object. A scalar's
    /// `{}` is constant and counts too: where it is written changes no
    /// object. A member
    /// of a template is instantiated only where used, and a constant
    /// (`constexpr`, a folded `constinit`) is emitted only where used, so
    /// neither counts.
    ///
    /// The interface PCH holds every TU's interface, so a definition it
    /// held would be emitted into every TU that loads it, including TUs
    /// that do not reach the owner. That object would then depend on the
    /// graph it was compiled in while its key is the TU's own
    /// (Compiler/Spec/Incremental.md#shared-across-graphs), and a tool
    /// whose graph lacks the owner could not link the object another tool
    /// stored. So the PCH leaves these out (pch_stream) and each TU writes
    /// the ones of the records its own plan defines.
    priv fn _dynamic_static(self, f: *Declarations::FieldDecl, owner: *Decl?) -> bool {
        if f->is_eval() {
            return false
        }

        if f->init_fold == Declarations::FieldFold::Int
            || f->init_fold == Declarations::FieldFold::True
            || f->init_fold == Declarations::FieldFold::False
            || f->init_fold == Declarations::FieldFold::Null {
            return false
        }

        return self._spell->owner_template_head(owner).size() == 0
    }

    /// The kinds that declare static fields: a class, a struct or a union.
    priv fn _has_statics(self, d: *Decl?) -> bool {
        return isa_and_present<Declarations::ClassDecl>(d)
            || isa_and_present<Declarations::StructDecl>(d)
            || isa_and_present<Declarations::UnionDecl>(d)
    }

    /// `[template <...>] inline [constinit] [thread_local] T R::s = init;`.
    /// The initializer of a static member's definition is in its class's
    /// scope, so a thunk is called by leaf, as a default calls it.
    priv fn _static_def(self, f: *Declarations::FieldDecl, owner: *Decl?) {
        // A thunked eval field is defined after its consteval thunk's body,
        // which a constant expression needs DEFINED (EmitIR::_eval_field_def).
        if f->is_eval() && f->init_fold == Declarations::FieldFold::Thunk {
            return
        }

        self._spell->each_form(
            owner,
            &null,
            fn () { self._static_form(f, owner) },
        )
    }

    priv fn _static_form(self, f: *Declarations::FieldDecl, owner: *Decl?) {
        var s = self._spell->owner_template_head(owner)
        s += "inline "
        var folded = f->init_fold == Declarations::FieldFold::Int
            || f->init_fold == Declarations::FieldFold::True
            || f->init_fold == Declarations::FieldFold::False
            || f->init_fold == Declarations::FieldFold::Null
        if f->is_eval() {
            s += "constexpr "
        } else if folded {
            s += "constinit "
        }

        if f->is_thread {
            s += "thread_local "
        }

        // The class body declared it `static const T s;` (`static const`
        // member); C++ rejects a definition whose type drops the const.
        var nm = self._spell->owner_qual(owner) + "::" + self._spell->leaf(f)

        s += if (f->is_const() || f->is_eval()) => (self._spell->const_decl(
                 f->type_,
                 nm,
             ))
             else => self._spell->decl(f->type_, nm)
        if f->init_fold == Declarations::FieldFold::None {
            if f->init != &null {
                self._ice(
                    f->name.range,
                    "InterfaceEmitter: a static field's initializer reached codegen unlowered; FieldInitLowering lowers every one",
                )
            }

            // `{}` value-initializes, as a local's does (EmitIR::_var_init).
            var vi = self._spell->default_init(f->type_, &null, owner)
            s += if (vi.size() > 0) => (" = " + vi) else => ("{}")
        } else {
            s += self._field_default(f)
        }

        s += ";"
        self._cg->out()->spell(f->name.range, s)
        // Compiler/Spec/Eval.md#deferred-conditions: the value an `eval if` was decided on (EmitIR::_global_var).
        var pin = DeclFacts::decl_fold_pin(f)
        if pin.size() > 0 {
            self._cg->out()->spell(
                f->name.range,
                "static_assert(" + nm + " == " + pin + ", \"EVAL.md 4.2b: an eval if was decided on this constant; Kairo's type facts and clang disagree on its value\");",
            )
        }
    }

    /// A C++ enumerator value. The 64-bit minimum has no literal (its
    /// magnitude is no long long), so it is spelled as an expression; a
    /// magnitude past the long long range takes `u`, which keeps clang from
    /// warning that the literal is too large for a signed type.
    prot fn _enum_value(self, c: Declarations::IntConst) -> string {
        return Speller::int_const(c)
    }
}

/// `__kairo_p.text(__kairo_b, "t", bytes, codepoints); ` for _fmt_fields.
priv fn _fmt_text_call(const t: string) -> string {
    var cp: usize = 0
    for var i: usize = 0; i < t.size(); ++i {
        // a UTF-8 continuation byte starts no codepoint
        if (t.data()[i] & 0xC0u8) != 0x80u8 {
            cp += 1
        }
    }

    return "__kairo_p.text(__kairo_b, " + Speller::c_string(t) + f", {t.size()}, {cp}); "
}
