/// --- The Kairo Project ------------------ Codegen/Interface/Records.k --- ///
///
///   InterfaceEmitter, part: records. Forward declarations (tier 0) and
///   record definitions (tier 1): the class head and its bases, the `using`
///   declarations and narrowing a base edge needs, members by visibility,
///   friends, the transfers C++ would otherwise define, and the asserts of a
///   record's body predicates.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::AttrFacts::AttrFacts
import AST::DeclFacts
import AST::EnumNiche::enum_niche_kind
import AST::Kind::DeclKind::DeclKind
import AST::LangItems::LowerTargets
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    RecordType,
    builtin_info,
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
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    ConstraintExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::default_visibility_of
import AST::ZeroSized::{
    ZstFieldForm,
    ZstVerdict,
    plain_enum_zero_sized,
    zst_decl_uses_helpers,
    zst_decl_verdict,
    zst_field_form,
    zst_marked,
}
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Stmts
import Codegen::Interface::Derived
import Codegen::Interface::Enums
import Codegen::Interface::Fields
import Codegen::Interface::Functions
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Interface::Interop
import Codegen::Plan::EmitPlan::{
    ExtScope,
    FileFriends,
    PlanMode,
    PlanNeed,
    PlanTier,
    plan_dm_fact,
}
import Codegen::Plan::Visitors::generator_push_form
import Codegen::Spell::Spell::{
    Speller,
    vis_priv,
    vis_prot,
    vis_pub,
}
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend InterfaceEmitter {
    /// # Tier 0

    priv fn _fwd_decl(self, d: *Decl) {
        self._spell->each_form(&null, d, fn () { self._fwd_form(d) })
    }

    priv fn _fwd_form(self, d: *Decl) {
        var s = self._spell->record_head(d)
        match d->kind {
            case DeclKind::ClassDecl {
                s += "class "
            } case DeclKind::StructDecl {
                s += "struct "
            } case DeclKind::UnionDecl {
                s += "union "
            } case DeclKind::EnumDecl {
                var *en = cast<Declarations::EnumDecl>(d)
                // An ADT is written as a record (_adt_def), so it is declared
                // as one; so is a zero-sized plain enum (_zero_enum_def).
                if self._plan->adt_record(d) != d || plain_enum_zero_sized(en) {
                    s += "struct "
                    s += self._spell->leaf(d)
                    s += ";"
                    self._cg->out()->spell(self._fwd_at(d), s)
                    return
                }

                s += "enum class "
                s += self._spell->leaf(d)
                s += " : "
                s += self._enum_underlying(en)
                s += ";"
                self._cg->out()->spell(self._fwd_at(d), s)
                return
            } default {
                self._ice(self._at(d), "InterfaceEmitter: not a type decl")
            }
        }

        s += self._spell->leaf(d)
        s += self._spell->spec_suffix(d) // `Store<P*>`: which specialization.
        s += ";"
        // On the decl's first byte, not its name: the name's byte goes to
        // the definition's name token (TokenSink::_claim).
        self._cg->out()->spell(self._fwd_at(d), s)
    }

    /// The tier-0 forward declarations of templates over a class-typed
    /// value parameter (Compiler/Spec/Eval.md#eval-classes, EmitPlan::value_param_record), each
    /// written as soon as every such class is defined: entries [0, `t0_end`) are tier 0, and tier 1 has written its entries before `at`.
    /// C++ needs the class complete at every declaration of the template,
    /// so tier 0 leaves these out, and a record that names `*Widget<...>`
    /// ahead of Widget's definition needs one (EmitPlan::_needs_complete
    /// orders that record after the class, so it follows this too).
    priv fn _vp_fwd_decls(self, t0_end: usize, at: usize, header: bool) {
        for var k: usize = 0; k < t0_end; ++k {
            var *f = &self._plan->entries[k]
            if f->scope != &null || f->witness != &null {
                continue
            }

            if !self._plan->value_param_record(f->decl, &null) {
                continue
            }

            if header && !f->own && f->need == PlanNeed::Complete { // included.
                continue
            }

            var done = false
            for var j: usize = 0; j < self._vp_declared.size(); ++j {
                if self._vp_declared[j] == f->decl {
                    done = true
                    break
                }
            }

            if done {
                continue
            }

            if self._vp_class_pending(f->decl, at) {
                continue
            }

            self._vp_declared.push(unwrap!(f->decl))
            var *fd? = f->decl
            self._wrapped(
                fd,
                fn () {
                    self._cg->out()->in_order(true)
                    self._fwd_decl(unwrap!(fd))
                    self._cg->out()->in_order(false)
                },
            )
        }
    }

    /// One of `d`'s value-parameter classes is defined by tier 1 at or
    /// after entry `at`: not yet written.
    priv fn _vp_class_pending(self, d: *Decl?, at: usize) -> bool {
        for var j: usize = at; j < self._plan->entries.size(); ++j {
            var *e = &self._plan->entries[j]
            if e->tier != PlanTier::Definitions {
                break
            }

            if e->scope != &null || e->witness != &null || e->eval_item != &null {
                continue
            }

            if self._plan->value_param_record(d, e->decl) {
                return true
            }
        }

        return false
    }

    /// This stream writes `d`'s out-of-line method definitions: a TU's own
    /// record (EmitIR emits every body of its program). A header or an
    /// include carries only the inline and template ones, and a record of
    /// another file is defined in that file's TU.
    priv fn _defines_methods(self, d: *Decl) -> bool {
        if self._plan->mode() != PlanMode::Preamble {
            return false
        }

        return Speller::fid_of(d) == self._plan->home()
    }

    priv fn _fwd_at(self, d: *Decl) -> SourceRange {
        if !d->range.is_valid() {
            return self._at(d)
        }

        return SourceRange::from_bounds(d->range.start, 1)
    }

    prot fn _enum_underlying(self, en: *Declarations::EnumDecl) -> string {
        if en->underlying != &null {
            return self._spell->_type(en->underlying)
        }

        return builtin_info(enum_niche_kind(en))->cxx.copy() // Sema's pick (EnumDecl::backing).
    }

    /// # Tier 1

    prot fn _type_def(self, d: *Decl) {
        self._spell->each_form(&null, d, fn () { self._type_form(d) })
        var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
        if sd != &null && sd->tuple_arity > 0 {
            self._fmt_tuple(unwrap!(sd), self._at(d))
        }
    }

    priv fn _type_form(self, d: *Decl) {
        match d->kind {
            case DeclKind::ClassDecl {
                self._record_def(d, "class")
            } case DeclKind::StructDecl {
                self._record_def(d, "struct")
            } case DeclKind::EnumDecl {
                self._enum_def(cast<Declarations::EnumDecl>(d))
            } case DeclKind::UnionDecl {
                self._record_def(d, "union")
            } default {
                self._ice(self._at(d), "InterfaceEmitter: not a type decl")
            }
        }

        self._size_assert(d)
    }

    /// A type of this file took its number from `d`'s size (TranslationUnit::
    /// size_pins): another layout fails the build. A zero-sized record has
    /// bytes of C++'s own, so its size is not compared.
    priv fn _size_assert(self, d: *Decl) {
        var *tu? = self._cg->tu
        if tu == &null {
            return
        }

        var unsafe *pin = unwrap!(tu)->size_pin(d)
        if pin == &null {
            return
        }

        var nm = self._spell->leaf(d)
        var s  = "static_assert(alignof(" + nm + ") == " + f"{pin->align}"
        if pin->size != 0 {
            s += " && sizeof(" + nm + ") == " + f"{pin->size}"
        }

        self._cg->out()->spell(
            self._at(d),
            s + ", \"Kairo read another size of '" + nm + "' in a type\");",
        )

        self._cg->out()->brk()
    }

    /// The definition, body-less (invariant 12): bases, nested types,
    /// fields, method declarations, the derived `op =` (the exception:
    /// _derived_assign), friends. A field's default is a constant or a
    /// call of its thunk (_field_default); parameter defaults are not
    /// declared. See the file header.
    ///
    /// Every type written inside the braces is spelled with `d` as its
    /// scope (Speller::_type), so the record's own nested types go out by
    /// leaf: qualified, a nested type of a class template would need the
    /// template's arguments, and inside the body the injected class name
    /// already supplies them. A nested record's definition passes itself.
    priv fn _record_def(self, d: *Decl, const kw: string) {
        var at       = self._at(d)
        var is_class = d->kind == DeclKind::ClassDecl
        var is_union = d->kind == DeclKind::UnionDecl
        var s        = self._spell->record_head(d)
        s += kw
        s += " "
        var name = self._spell->leaf(d) + self._spell->spec_suffix(d)

        // Only ever forward-declared (a nested `struct Cell;` whose body
        // lives elsewhere): a declaration, never an empty definition, which
        // would give it a layout it does not have. Sema has refused every
        // by-value use (TypeCycleCheck, Substitution::why_no_default).
        if DeclFacts::decl_only_forward(d) {
            self._cg->out()->spell(at, s + name + ";")
            return
        }

        // `@packed` / `@align(N)`: on the definition only, between the
        // class-key and the name, where C++ puts a record's attributes.
        // Sema predicted the same layout (EnumLayoutQuery::_plain_record_size).
        s += AttrFacts::record_attr(d, self._ms_abi())
        // a zero-sized union is memberless: its
        // members' alignment is stated, since no member carries it
        var zst_union = is_union && zst_decl_verdict(d) == ZstVerdict::Yes
        if zst_union {
            var ufs = DeclFacts::decl_fields(d)
            for var i: usize = 0; i < ufs.size(); ++i {
                var *uf = ufs[i]
                if !is_null_addr(uf) && !uf->is_static() && uf->type_ != &null {
                    s += "alignas(" + self._spell->_type(uf->type_, &null, d) + ") "
                }
            }
        }

        s += name

        if is_class {
            var *n = cast<Declarations::ClassDecl>(d)
            for var i: usize = 0; i < n->derives_list.size(); ++i {
                var *e = n->derives_list.get(i)
                if is_null_addr(e) {
                    continue
                }

                s += if (i == 0) => (" : ") else => ", "
                if e->is_virtual {
                    s += "virtual "
                }

                s += self._base_access()
                s += " "
                s += self._spell->_type(e->base)
            }
        }

        s += " {"
        self._copy_var_primary(d)
        self._cg->out()->spell(at, s)
        // Which body this is, for the pin beside each instance (Compiler/Spec/Generics.md#where-groups-on-generic-functions).
        var tag = self._spec_tag(d)
        if tag >= 0 {
            var line = f"static constexpr unsigned {LowerTargets::spec_tag()} = {tag}u;"
            if is_class {
                line = "public: " + line + " private:"
            }

            self._cg->out()->spell(at, line)
        }

        if AttrFacts::is_relocatable(d) {
            // Its own name, not `true`: a derived record inherits the
            // member, and is relocatable only if it says so itself.
            var line = f"using {LowerTargets::relocatable_marker()} = {name};"
            if is_class {
                line = "public: " + line + " private:"
            }

            self._cg->out()->spell(at, line)
        }

        // the put a generic f-string hole keys on (fmt_self_mark); its own
        // name for the same reason as above
        if is_class && cast<Declarations::ClassDecl>(d)->formats_self {
            self._cg->out()->spell(
                at,
                f"public: using {LowerTargets::fmt_self_mark()} = {name}; private:",
            )
        }

        var cm = self._spell->c_mark(d, name)
        if cm.size() > 0 {
            self._cg->out()->spell(
                at,
                if is_class => ("public: " + cm + " private:") else => cm,
            )
        }

        self._body_predicate_asserts(d)
        // An ADT payload is built inside its union by `new (&member) P(...)`,
        // which must not depend on the TU including <new>: this placement
        // form, found in the class before any global one, is what it calls.
        if isa<Declarations::StructDecl>(d) && cast<Declarations::StructDecl>(d)->is_adt_payload {
            self._cg->out()->spell(
                at,
                "static void* operator new(" + builtin_info(
                    BuiltinKind::USize,
                )->cxx + ", void* p) noexcept { return p; }",
            )
        } else if !is_union {
            // C++'s `new X` / `delete p` on a Kairo record go to Kairo's
            // allocator (_cxx_alloc_ops). Public in a class, whose C++
            // default is private, and back: what follows assumes it.
            var here = is_class && self._cxx_alloc_here(d)
            if here {
                self._cg->out()->spell(at, "public:")
            }

            self._cxx_alloc_ops(d, name, at)
            if here {
                self._cg->out()->spell(at, "private:")
            }
        }

        // Default access follows the keyword: a Kairo struct's members are
        // public unless marked; in a class only the VARIABLES are private
        // unless marked, and methods, constructors and nested types are
        // public (classes.md, Default visibility).
        var cur_access = if (is_class) => (vis_priv()) else => vis_pub()

        // A record that may be zero-sized is marked so (_zst_marks), else an
        // empty class keeps C++'s one byte. One global scope cannot name
        // carries the mark in its body, publicly: `__kairo_zst_mark` reads it.
        if zst_marked(d) && !Speller::global_nameable(d) {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._cg->out()->spell(
                at,
                "using " + LowerTargets::zst_tag() + " = " + name + ";",
            )
        }

        // Nested types first: a field may name one.
        var *dc? = Speller::dc_of(d)
        if dc != &null {
            for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                var *nd = *dc->dc_decls.get(i)
                if is_null_addr(nd) {
                    continue
                }

                if isa<Declarations::VisibilityGroupDecl>(nd) { // members are pointers back into the lists below.
                    continue
                }

                if !self._is_type(nd) {
                    continue
                }

                // An anonymous union is not a nested type: it has no name to
                // define it under, and its one declaration is the field
                // below that holds it (_anon_union_field).
                if isa<Declarations::UnionDecl>(nd)
                    && cast<Declarations::UnionDecl>(nd)->is_anonymous {
                    continue
                }

                // A forward declaration and its definition in one body
                // (`struct Cell;` ... `struct Cell { }`) are one entity, and
                // its representative is the definition: emit it at the link
                // that IS the representative, once. Every other link would
                // define it again (clang: "redefinition of 'Cell'").
                var *rep? = Speller::rep(nd)
                if rep != nd && DeclFacts::decl_ffi_tag_target(nd) == &null {
                    continue
                }

                cur_access = self._access(
                    cur_access,
                    self._cxx_vis(nd),
                    false,
                    at,
                )

                self._type_def(unwrap!(rep))
            }

            // Member aliases, in declaration order, before any field or
            // method: an alias is usually named in the record's own
            // signatures (`promise_type`, which <coroutine>'s primary reads as
            // `typename R::promise_type`), and a C++ declaration cannot use a
            // member declared below it: only a body sees the whole class.
            // After the nested types, because an alias may name one. An alias
            // can only refer to what the record itself can name, and Kairo
            // does not let it name a later field, so hoisting is safe.
            for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                var *nd = *dc->dc_decls.get(i)
                if is_null_addr(nd) || !isa<Declarations::TypeAliasDecl>(nd) {
                    continue
                }

                var *ta = cast<Declarations::TypeAliasDecl>(nd)
                if ta->aliased == &null {
                    continue
                }

                cur_access = self._access(
                    cur_access,
                    self._cxx_vis(nd),
                    false,
                    at,
                )

                var us = self._spell->template_head(nd)
                us += "using " + self._spell->leaf(nd) + " = " + self._spell->_type(
                    ta->aliased,
                    &null,
                    d,
                ) + ";"
                self._cg->out()->spell(self._at(nd), us)
            }
        }

        // The fields in the order the record stores them: C++ lays a class
        // out in the order its members are declared.
        var fields  = DeclFacts::decl_stored_fields(d)
        var methods = DeclFacts::decl_methods(d)

        // An ADT payload is only ever built whole, from its variant's
        // values (the enum's constructors), and sits in the enum's union.
        var payload = isa<Declarations::StructDecl>(d)
            && cast<Declarations::StructDecl>(d)->is_adt_payload
        // C++ takes one default member initializer per union: a field's own
        // default (SC359E allows one) wins, else the zeroing member after
        // the loop carries it.
        var union_open      = is_union && !payload && !zst_union
        var union_has_field = false
        var union_first     = union_open
        for var i: usize = 0; i < fields.size(); ++i {
            var *f? = fields[i]
            if f != &null && !f->is_static() && !f->is_anonymous_union {
                union_has_field = true
                if self._field_default_value(f, "").size() > 0 {
                    union_open = false
                }
            }
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) {
                continue
            }

            cur_access = self._access(
                cur_access,
                self._cxx_vis(f),
                is_class,
                at,
            )

            // a zero-sized union is memberless: a member read is the value
            // at the union's address (ZstLowering)
            if zst_union && !f->is_static() {
                continue
            }

            // Before anything spells the field: it has no name.
            if f->is_anonymous_union {
                union_first = false
                self._anon_union_field(f, d)
                continue
            }

            var fs = ""
            // `@align(N)` on the field: GNU `aligned` leads its declaration;
            // so does the cap of the record's `@pack(N)` Sema marked it with.
            fs += AttrFacts::decl_align_attr(f)
            if f->pack_align != 0 {
                fs += AttrFacts::pack_cap_attr(
                    f,
                    d,
                    self._spell->_type(f->type_, &null, d),
                )
            }

            // the alignment ZstLowering stamped on a field past zero-sized
            // ones, whose members do not move it
            if f->zst_next_align != 0 {
                fs += f"__attribute__((aligned({f->zst_next_align}))) "
            }

            for var z: usize = 0; z < f->zst_next_like.size(); ++z {
                fs += "__attribute__((aligned(alignof(decltype(" + self._spell->leaf(
                    f->zst_next_like[z],
                ) + "))))) "
            }

            if f->is_static() {
                fs += "static "
            }

            if f->is_static() && f->is_thread {
                fs += "thread_local "
            }

            if f->is_mutable {
                fs += "mutable "
            }

            // An eval field is `static const T k;` here and `constexpr` at its
            // definition (_static_def; Compiler/Spec/Eval.md#eval-bindings).
            // the layout and this member agree only through the attribute
            if !f->is_static()
                && Speller::field_overlap(f) != (zst_field_form(f) != ZstFieldForm::Plain) {
                self._ice(
                    self._at(f),
                    "InterfaceEmitter: a field the layout overlaps has no '@overlap', or the other way round; ZstLowering stamps it",
                )
            }

            if Speller::field_overlap(f) {
                fs += self._spell->overlap_field_decl(f, i, d)
            } else if f->is_const() || f->is_eval() {
                fs += self._spell->const_decl(
                    f->type_,
                    self._spell->leaf(f),
                    &null,
                    d,
                )
            } else {
                fs += self._spell->decl(
                    f->type_,
                    self._spell->leaf(f),
                    &null,
                    d,
                )

                fs += AttrFacts::bitfield_suffix(f)
            }

            // A static's value is its definition's (_static_defs), never an
            // in-class initializer, which C++ refuses on a non-const static.
            if !f->is_static() {
                var dflt = self._member_default(f, d, !payload && !is_union)
                // The first member keeps the default when `{}` can build it
                // (it stays the active member of a constant evaluation,
                // which a string literal's pointer union needs), and clears
                // the whole object first outside one.
                if union_open && union_first && DeclFacts::union_first_default(f) {
                    var zero = " = ((void)(__builtin_is_constant_evaluated() || "
                    zero += "__builtin_memset((void *)this, 0, sizeof(*this))), "
                    dflt = zero + "decltype(" + self._spell->leaf(f) + "){})"
                    union_open = false
                }

                union_first = false
                fs += dflt
            }

            fs += ";"
            self._cg->out()->spell(f->name.range, fs)
        }

        // A union with no field default is zero bytes, whatever its fields
        // (a payload enum or a record with only argument constructors has no
        // default to run). Where the first member cannot carry the default
        // (above), one default member initializer on a member after the
        // fields clears the whole object and runs no field's constructor;
        // it also gives C++ a default constructor where a member's own is
        // non-trivial. A constant evaluation takes the plain 0 (memset is no
        // constant expression; static storage is already zero).
        if union_open && union_has_field {
            self._cg->out()->spell(
                at,
                "unsigned char __kairo_zero = (__builtin_is_constant_evaluated() ? 0 : (__builtin_memset((void *)this, 0, sizeof(*this)), 0));",
            )
        }

        // the overlapped fields' offsets their wrappers read (field_offsets),
        // beside the fields
        var zo = if (zst_union) => ("") else => self._spell->field_offsets(d, fields)
        if zo.size() > 0 {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._spell->quiet_offsets(at, true)
            self._cg->out()->spell(at, zo)
            self._spell->quiet_offsets(at, false)
        }

        // Two passes: an explicit specialization is declared after every
        // primary it may specialize, wherever it was written.
        for var k: usize = 0; k < methods.size() * 2; ++k {
            var *m = methods[k % methods.size()]
            if is_null_addr(m) || Speller::is_fn_spec(m) != (k >= methods.size()) {
                continue
            }

            cur_access = self._access(cur_access, self._cxx_vis(m), false, at)

            // A method defined out of line (EmitIR::_method) is declared on
            // its first byte, not its name, as _fwd_decl declares a type:
            // only one exact token gets the name's byte (TokenSink::_claim),
            // and the definition is the one that keeps it. Clang reports at
            // the definition (what a constructor fails to initialize, an
            // incomplete result type) and its lookup finds the definition, so
            // its "declared here" notes do too; on the name the definition's
            // walked to its `{` or lines away (for constructors).
            // Only where this stream writes the definition: a class another
            // TU defines, or a header's, keeps the name for the declaration,
            // which is all the C++ that includes it sees.
            var mat = self._at(m)
            if m->has_body()
                && m->body_kind == Declarations::FnBodyKind::Block
                && m->ci_split == 0
                && (self._is_ctor(m, d) || self._defines_methods(d)) {
                mat = self._fwd_at(m)
            }

            self._spell->each_form(
                &null,
                m,
                fn () { self._cg->out()->spell(mat, self._method_decl(m, d)) },
            )
        }

        cur_access = self._subscript_forwarders(d, methods, cur_access, at)
        cur_access = self._protocol_members(d, methods, cur_access, at)

        if is_class {
            cur_access = self._base_usings(
                cast<Declarations::ClassDecl>(d),
                cur_access,
                at,
            )
        }

        if is_class {
            cur_access = self._edge_narrowing(
                cast<Declarations::ClassDecl>(d),
                cur_access,
                at,
            )
        }

        // Each constructor that initializes a field in place: its slot record,
        // its pre-function and the constructor that takes the slots
        // (_split_ctor_decls). Private: only the public constructor calls
        // them.
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || m->ci_split == 0 {
                continue
            }

            cur_access = self._access(cur_access, vis_priv(), false, at)
            self._split_ctor_decls(m, d)
        }

        // Braces build a struct field by field whatever constructors it
        // declares: the memberwise constructor is what they call. A record
        // that leaves a field unset declares the two of _unset_ctors, so
        // it is no aggregate and braces call the memberwise one too.
        var keeps_unset = !payload && !is_union && DeclFacts::record_keeps_unset(d)
        if self._writes_memberwise(d) {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._memberwise_ctor(d, at)
        }

        if keeps_unset {
            self._unset_ctors(d, at)
        }

        // f"{v}" on a struct with no conversion prints its fields
        // (_fmt_fields); a tuple's text stands beside it (_fmt_tuple)
        if isa<Declarations::StructDecl>(d)
            && !payload
            && !d->is_implicit
            && !cast<Declarations::StructDecl>(d)->is_null_type
            && !cast<Declarations::StructDecl>(d)->has_ffi_linkage() {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._fmt_fields(d, at)
        }

        // f"{v}" on a library container with no conversion prints its
        // elements: the public way to its `prot` method. A partial
        // specialization is a class of its own and gets its own.
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || !OperatorFacts::is_elements_text(m) {
                continue
            }

            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._cg->out()->spell(
                at,
                "template <class __kairo_S> __kairo_S " + LowerTargets::fmt_elements() + "() const { return this->template " + self._fn_name(
                    m,
                ) + "<__kairo_S>(); }",
            )
        }

        // The comparisons derived from a member `op <=>` (_derived_cmps).
        cur_access = self._derived_cmps(d, cur_access, at)

        // `op =`, derived from the transfer constructor (_derived_assign).
        // Public, as C++'s implicit one is.
        if self._assign_form_of(d) != Declarations::AssignForm::Implicit {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._derived_assign(d)
        } else if self._implicit_transfer_of(d) != Declarations::ImplicitTransfer::None {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._implicit_transfers(d)
        }

        // `__builtin_dynamic_size` / `_align`'s hidden virtual: last, so the
        // `public:` it needs changes no other member's access.
        if is_class && Speller::has_virtual_dtor(d) {
            cur_access = self._access(cur_access, vis_pub(), false, at)
            self._layout_virtual(d, at)
        }

        cur_access = self._dm_member(d, cur_access, at)
        self._eval_asserts(d, at)
        self._friends(d)

        self._cg->out()->spell(at, "};")
        self._copy_var_instances(d)
        // `null_t`'s one value, `::builtin::null` to a C++ host. Inline, so
        // every TU that includes the record has it and none owns it.
        if isa<Declarations::StructDecl>(d) && cast<Declarations::StructDecl>(d)->is_null_type {
            self._cg->out()->spell(
                at,
                "inline constexpr " + self._spell->leaf(
                    d,
                ) + " " + LowerTargets::null_constant() + "{};",
            )
        }

        self._cg->out()->brk()
    }

    /// `virtual const size_t* __kairo_layout() const noexcept`, in every class
    /// with a virtual destructor (Speller::has_virtual_dtor): the most
    /// derived class's {sizeof, alignof}, which `__builtin_dynamic_size` /
    /// `_align` read (EmitIR::_dynamic_layout_body) so that `destroy<Base>`
    /// gives a sized allocator the size it allocated. A pointer to a
    /// constant pair rather than a struct, so no helper type has to be
    /// declared ahead of the class, and every override has the same return
    /// type. Defined in the class: it is the same text in every TU.
    priv fn _layout_virtual(self, d: *Decl, at: SourceRange) {
        var sz = "decltype(sizeof(0))"
        var me = self._spell->leaf(d)
        var ov = if (Speller::layout_overrides(d)) => (" override") else => ""
        self._cg->out()->spell(
            at,
            "virtual const " + sz + "* " + LowerTargets::layout_virtual() + "() const noexcept" + ov + " { static constexpr " + sz + " l[2] = { sizeof(" + me + "), alignof(" + me + ") }; return l; }",
        )
    }

    /// `using B::m;` for every method name `d` declares that a direct base
    /// B also answers with a method. Kairo MERGES a base's members with the
    /// derived class's (Compiler/Spec/Generics.md#partial-selection, the `needs_using` rule) and
    /// overload resolution picks among all of them; C++ name lookup stops at
    /// the derived class, so without this `d.f(x)` that Kairo bound to the
    /// base's `f(f64)` went to the derived `f(i32)` through a conversion:
    /// a silent miscompile. The using-declaration makes C++'s overload set
    /// Kairo's. An override still overrides: a derived member hides the
    /// using-declared base member of the same signature ([namespace.udecl]/14).
    /// Constructors, the destructor and compiler-made members are never
    /// brought in (constructors are not inherited, and a made member's name
    /// is its own class's).
    priv fn _base_usings(self, d: *Declarations::ClassDecl, cur_in: u8, at: SourceRange) -> u8 {
        var cur  = cur_in
        var own  = self._spell->leaf(d)
        var done = llvm::SmallVector<string, 32>()
        for var i: usize = 0; i < d->methods.size(); ++i {
            var *m = d->methods[i]
            if is_null_addr(m) || m->is_implicit {
                continue
            }

            var nm = self._spell->leaf(m)
            if nm.size() == 0 || nm == own || nm.data()[0] == ('~' as u8) {
                continue
            }

            var dup = false
            for var k: usize = 0; k < done.size(); ++k {
                if done[k] == nm {
                    dup = true
                    break
                }
            }

            if dup {
                continue
            }

            done.push_back(nm.copy())
            for var j: usize = 0; j < d->derives_list.size(); ++j {
                var *e = d->derives_list.get(j)
                if is_null_addr(e) || is_null_addr(e->base) {
                    continue
                }

                var seen: [*Decl]
                var found = self._base_method_named(
                    self._edge_decl(e),
                    nm,
                    &seen,
                    0,
                    Speller::fid_of(d),
                )

                if found == 0 || found == 255 {
                    continue
                }

                // At the base members' own access, narrowed by a `priv` /
                // `prot` edge (_edge_narrowing): a public using of a
                // protected member would make it public through d.
                var want = found
                if (e->visibility == vis_priv() || e->visibility == vis_prot())
                    && e->visibility < want {
                    want = e->visibility
                }

                cur = self._access(cur, want, false, at)
                self._cg->out()->spell(
                    at,
                    "using " + self._spell->qualifier(e->base) + "::" + nm + ";",
                )
            }
        }

        return cur
    }

    /// `derives priv B` / `derives prot B`: the base stays public (a private
    /// base would refuse the upcast Kairo allows from another file, and null
    /// the checked downcast at run time), and the narrowing is said the other
    /// way, `private: using B::x;` (`protected:` for `prot`) for every name
    /// d inherits through the edge and does not declare itself. Through d, and
    /// whatever derives d, those names are then private (protected); through
    /// a `*B` they are B's own, by Kairo's rule (AccessCheck::_check_edges).
    /// Left alone: B's constructors and destructor, names d declares (its own
    /// hide B's, and _base_usings brings in the shared method names), nested
    /// types, a name one of whose members d cannot name (private to a base in
    /// another file: hidden from d anyway), and a name already narrower than
    /// the edge. Members of B's own bases are reached only through B's public
    /// edges. One using takes a whole overload set at one level, the
    /// narrowest of the edge's and the members' own.
    priv fn _edge_narrowing(self, d: *Declarations::ClassDecl, cur_in: u8, at: SourceRange) -> u8 {
        var cur            = cur_in
        var dd:   *Decl    = d
        var fid            = Speller::fid_of(dd)
        var mine: [string]
        for var i: usize = 0; i < d->fields.size(); ++i {
            if !is_null_addr(d->fields[i]) {
                mine.push(self._spell->leaf(d->fields[i]))
            }
        }

        for var i: usize = 0; i < d->methods.size(); ++i {
            if !is_null_addr(d->methods[i]) {
                mine.push(self._spell->leaf(d->methods[i]))
            }
        }

        for var j: usize = 0; j < d->derives_list.size(); ++j {
            var *e = d->derives_list.get(j)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var ev = e->visibility
            if ev != vis_priv() && ev != vis_prot() {
                continue
            }

            var names: [string]
            var acc:   [u8]
            var seen:  [*Decl]
            self._edge_names(self._edge_decl(e), fid, &names, &acc, &seen, 0)

            var bs = self._spell->_type(e->base)
            for var k: usize = 0; k < names.size(); ++k {
                var nm = names[k].copy()
                if acc[k] == 255 {
                    continue
                }

                var dup = false
                for var q: usize = 0; q < mine.size(); ++q {
                    if mine[q] == nm {
                        dup = true
                        break
                    }
                }

                if dup {
                    continue
                }

                // VIS_PRIV < VIS_PROT < VIS_PUB: the narrower of the two.
                var want = if (ev < acc[k]) => (ev) else => acc[k]
                if want == acc[k] {
                    continue
                }

                cur = self._access(cur, want, false, at)
                self._cg->out()->spell(at, "using " + bs + "::" + nm + ";")
            }
        }

        return cur
    }

    /// The member names class `b` (and its bases through public edges)
    /// lets a deriving class of file `fid` inherit: fields and methods,
    /// each name once, with the narrowest C++ access of its members, or 255
    /// when one of them is private to another file.
    priv fn _edge_names(self,
                        b:     *Decl?,
                        fid:   u32,
                        names: *[string],
                        acc:   *[u8],
                        seen:  *[*Decl],
                        depth: u32) {
        if b == &null || depth > 64 || !isa<Declarations::ClassDecl>(b) {
            return
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == b {
                return
            }
        }

        seen->push(b)
        var *cd     = cast<Declarations::ClassDecl>(b)
        var own     = self._spell->leaf(b)
        var members = llvm::SmallVector<*Decl, 8>()
        for var i: usize = 0; i < cd->fields.size(); ++i {
            if !is_null_addr(cd->fields[i]) {
                members.push_back(cd->fields[i])
            }
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            if !is_null_addr(cd->methods[i]) {
                members.push_back(cd->methods[i])
            }
        }

        for var i: usize = 0; i < members.size(); ++i {
            var *m = members[i]
            if m->is_implicit {
                continue
            }

            var *fd? = dyn_cast<Declarations::FieldDecl>(m)
            if fd != &null && fd->is_anonymous_union {
                continue
            }

            var nm = self._spell->leaf(m)
            if nm.size() == 0 || nm == own || nm.data()[0] == ('~' as u8) {
                continue
            }

            var a = self._spell->cxx_access(m)
            if a == vis_priv() && Speller::fid_of(m) != fid {
                a = 255
            }

            var at = names->size()
            for var k: usize = 0; k < names->size(); ++k {
                if (*names)[k] == nm {
                    at = k
                    break
                }
            }

            if at == names->size() {
                names->push(nm)
                acc->push(a)
                continue
            }

            if (*acc)[at] == 255 || a == 255 {
                (*acc)[at] = 255
                continue
            }

            if a < (*acc)[at] {
                (*acc)[at] = a
            }
        }

        for var j: usize = 0; j < cd->derives_list.size(); ++j {
            var *e = cd->derives_list.get(j)
            if is_null_addr(e) || e->visibility == vis_priv() || e->visibility == vis_prot() {
                continue
            }

            self._edge_names(
                self._edge_decl(e),
                fid,
                names,
                acc,
                seen,
                depth + 1,
            )
        }
    }

    /// The record a base edge names, as the declaration its members are
    /// written in: the specialization that serves an instance, else the
    /// primary (an implicit instance's own list may still be empty).
    priv fn _edge_decl(self, e: *Declarations::InheritEdge) -> *Decl? {
        if is_null_addr(e->base) || e->base->canonical == &null {
            return &null
        }

        var *r? = dyn_cast_if_present<RecordType>(
            canon_unqual(e->base->canonical),
        )

        if r == &null {
            // `derives A`, A the class's own type parameter: the names its
            // body shares with its base are the ones A's `derives` bound
            // declares, and `using A::m;` finds them in every argument.
            r = Speller::param_bound(
                dyn_cast_if_present<Types::GenericParamType>(
                    canon_unqual(e->base->canonical),
                ),
            )
        }

        if r == &null || r->decl == &null {
            return &null
        }

        return Speller::layout_of(r->decl, self._cg->instances)
    }

    /// Whether class `b` or a base of it has a method spelled `nm`, and at
    /// what C++ access a using-declaration in a class of file `fid` may
    /// bring them in: 0 none; VIS_PUB / VIS_PROT / VIS_PRIV, the narrowest
    /// of the overloads (one using takes the whole set at one level); 255
    /// one the deriving class cannot name (private, in another file, so
    /// not befriended), and a using naming it is clang's access error.
    priv fn _base_method_named(self,
                               b:        *Decl?,
                               const nm: string,
                               seen:     *[*Decl],
                               depth:    u32,
                               fid:      u32) -> u8 {
        if b == &null || depth > 64 || !isa<Declarations::ClassDecl>(b) {
            return 0
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == b {
                return 0
            }
        }

        seen->push(b)
        var *cd     = cast<Declarations::ClassDecl>(b)
        var hit: u8 = 0
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) || m->is_implicit {
                continue
            }

            if self._spell->leaf(m) != nm {
                continue
            }

            var a = self._spell->cxx_access(m)
            if a == vis_priv() && Speller::fid_of(m) != fid {
                return 255
            }

            // VIS_PRIV < VIS_PROT < VIS_PUB: the narrowest is the smallest.
            if hit == 0 || a < hit {
                hit = a
            }
        }

        if hit != 0 {
            return hit
        }

        for var j: usize = 0; j < cd->derives_list.size(); ++j {
            var *e = cd->derives_list.get(j)
            if is_null_addr(e) {
                continue
            }

            var r = self._base_method_named(
                self._edge_decl(e),
                nm,
                seen,
                depth + 1,
                fid,
            )

            if r != 0 {
                return r
            }
        }

        return 0
    }

    /// Friends: every same-file extension scope of the record, so an
    /// extension member written beside the type can reach its privates.
    /// One line per scope covers every member, generic or not, and each
    /// struct was declared in tier 0, so its qualified name needs no other
    /// prior declaration. A record's and an ADT's (_adt_def) alike.
    ///
    /// Then, for a record with a non-public member, the rest of its file
    /// (EmitPlan::file_friends, which says what each line needs declared
    /// first and what is left out): its records, its other extension
    /// scopes, its functions, the witnesses of what it declares it
    /// implements, and `main`. That is C++'s spelling of Kairo's `priv`:
    /// the class and every function of its file.
    prot fn _friends(self, d: *Decl) {
        var fs: [*ExtScope]
        self._plan->friend_scopes_of(d, &fs)
        for var i: usize = 0; i < fs.size(); ++i {
            self._cg->out()->spell(
                self._at(fs[i]->anchor),
                "friend struct " + self._scope_qual(fs[i]) + ";",
            )
        }

        if fs.size() > 0 && self._cg->opts.extension_member_wrappers {
            self._ice(
                self._at(d),
                "InterfaceEmitter: extension_member_wrappers is on but wrapper emission is not written; leave it off",
            )
        }

        var ff = FileFriends()
        self._plan->file_friends(d, &ff)
        if !ff.needed {
            return
        }

        var at = self._at(d)
        for var i: usize = 0; i < ff.records.size(); ++i {
            var *r = ff.records[i]
            var q  = self._spell->qual_name(r)
            if Speller::template_params(r).size() == 0 {
                // The friend-type form: no class-key to disagree with the
                // definition's (a mismatch is in the mangling on MSVC).
                self._cg->out()->spell(at, "friend " + q + ";")
                continue
            }

            var key = if (isa<Declarations::ClassDecl>(r)) => ("class")
                      else => (if (isa<Declarations::UnionDecl>(r)) => ("union") else => "struct")
            // Its own parameter names could redeclare d's: spelled as
            // __kairo_ft<i>, requires-clause included (rename_tparams).
            self._spell->rename_tparams = r
            var head = self._spell->template_head(r)
            self._spell->rename_tparams = &null
            self._cg->out()->spell(at, head + "friend " + key + " " + q + ";")
        }

        for var i: usize = 0; i < ff.scopes.size(); ++i {
            self._cg->out()->spell(
                at,
                "friend struct " + self._spell->ext_scope_name(ff.scopes[i]) + ";",
            )
        }

        for var i: usize = 0; i < ff.fns.size(); ++i {
            var *f  = ff.fns[i]
            var far = ff.far[i] != 0
            self._spell->rename_tparams = f
            self._spell->each_form(
                &null,
                f,
                fn () {
                    var ft = self._friend_fn_text(f, far)
                    // A generator's push form is a second function written from the
                    // same body, so it reaches what the generator reaches.
                    if generator_push_form(f, self._cg->instances) {
                        ft += self._push_friend_text(f, far)
                    }

                    self._cg->out()->spell(at, ft)
                },
            )

            self._spell->rename_tparams = &null
        }

        for var i: usize = 0; i < ff.ifaces.size(); ++i {
            var *iface = ff.ifaces[i]
            var h      = "template <class " + LowerTargets::friend_tparam(0)
            var gps    = DeclFacts::decl_generic_params(iface)
            for var k: usize = 0; k < gps.size(); ++k {
                h += ", class " + LowerTargets::friend_tparam(k + 1)
            }

            self._cg->out()->spell(
                at,
                h + "> friend struct " + self._spell->witness_name(iface) + ";",
            )
        }

        for var i: usize = 0; i < ff.globals.size(); ++i {
            self._cg->out()->spell(
                at,
                "friend " + self._spell->ginit_decl(ff.globals[i]) + ";",
            )
        }
    }

    /// The declarator-id of friend `f`: its own name, or `(::ns::f)`
    /// when `qualified`. The parentheses keep a return type that ends in a
    /// name (`::builtin::Null<long>`, `decltype(sizeof(0))`) from lexing
    /// together with `::ns::f` as one nested-name-specifier.
    priv fn _friend_declarator(self, f: *Declarations::FunctionDecl, qualified: bool) -> string {
        if !qualified {
            return self._fn_name(f)
        }

        return "(" + self._spell->qual_name(f) + self._spell->form_name(f) + ")"
    }

    /// The push form of generator `f` as a friend (_friend_fn_text).
    priv fn _push_friend_text(self, f: *Declarations::FunctionDecl, qualified: bool) -> string {
        var s = self._spell->template_head(f) + "friend bool "
        s += self._friend_declarator(f, qualified)
        var ps = self._params(f, false, &null)
        if ps.size() > 0 {
            ps += ", "
        }

        return s + "(" + ps + self._push_sink(f, &null) + ") noexcept;"
    }

    /// `friend R f(P...) noexcept;`, or with its template head: the
    /// function's own declaration (_free_fn_text) as a friend may repeat it, with the head,
    /// `consteval` and `noexcept` kept (a redeclaration must agree on each), no attribute and
    /// no linkage (a friend declaration may carry neither; EmitPlan::file_friends leaves out a
    /// function that needs one). Unqualified, it names, or first declares, the function in
    /// the record's namespace, which file_friends made sure is its own;
    /// `qualified`, it names one declared ahead of the record
    /// (EmitPlan::friend_early).
    /// A definition of a C++-declared function (Speller::defines_foreign)
    /// repeats the header's declaration, as the definition itself does.
    priv fn _friend_fn_text(self, f: *Declarations::FunctionDecl, qualified: bool) -> string {
        if Speller::defines_foreign(f) {
            return "friend " + self._spell->foreign_head(
                f,
                self._spell->qual_name(f),
            ) + ";"
        }

        var s = self._spell->template_head(f)
        s += "friend "
        // The calling convention is no attribute in that sense: it is part
        // of the function's type, so every redeclaration must repeat it.
        var cc = f->call_conv
        if cc == 0 && f->canonical_decl() != &null {
            cc = f->canonical_decl()->call_conv
        }

        s += Speller::call_conv_attr(cc)
        s += Speller::compile_time_kw(f)

        s += self._spell->declared_return(f)
        s += " "
        s += self._friend_declarator(f, qualified)
        s += "("
        s += self._params(f, false, &null)
        s += ")"
        if f->no_unwind {
            s += " noexcept"
        }

        return s + ";"
    }

    /// The transfers ClassLifecycle chose for a record that writes a
    /// destructor and no transfer constructor; None for anything else.
    prot fn _implicit_transfer_of(self, d: *Decl) -> Declarations::ImplicitTransfer {
        if isa<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(d)->implicit_transfer
        }

        if isa<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(d)->implicit_transfer
        }

        return Declarations::ImplicitTransfer::None
    }

    /// The derived `op =` slots ClassLifecycle wrote on a record; Implicit
    /// and null for anything else.
    prot fn _assign_form_of(self, d: *Decl?) -> Declarations::AssignForm {
        if isa_and_present<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(unwrap!(d))->assign_form
        }

        if isa_and_present<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(unwrap!(d))->assign_form
        }

        return Declarations::AssignForm::Implicit
    }

    prot fn _assign_from_of(self, d: *Decl) -> *Declarations::FunctionDecl? {
        if isa<Declarations::ClassDecl>(d) {
            return cast<Declarations::ClassDecl>(d)->assign_from
        }

        if isa<Declarations::StructDecl>(d) {
            return cast<Declarations::StructDecl>(d)->assign_from
        }

        return &null
    }

    /// The value predicates generic record `d`'s template head cannot
    /// carry (Speller::body_predicates), as static_asserts at the top of
    /// its body, asserted per instance: every instance Sema homed is
    /// explicitly instantiated, so each is checked, as a function's are by
    /// its body's asserts (EmitIR::_body). An ADT enum's go in the record it
    /// is written as (_adt_def).
    prot fn _body_predicate_asserts(self, d: *Decl) {
        var bps = self._spell->body_predicates(d)
        if bps.size() == 0 {
            return
        }

        var *pir?  = self.ir
        var own_ir = EmitIR(self._cg)
        if pir == &null {
            pir = &own_ir
        }

        for var i: usize = 0; i < bps.size(); ++i {
            self._cg->out()->spell(bps[i]->range, "static_assert(")
            pir->emit(bps[i])
            self._cg->out()->spell(
                bps[i]->range,
                ", \"requires clause of '" + self._spell->leaf(d) + "' not satisfied\");",
            )
        }
    }

    /// The `eval assert`s written in record `d`'s body, in one static member
    /// function nothing calls (LowerTargets::eval_asserts): its body is a
    /// complete-class context, so an assertion sees the complete record,
    /// its own `sizeof` included. A generic record's is a member of the
    /// class template, instantiated by each instance's explicit
    /// instantiation in its home TU, so every instance is checked with its
    /// arguments, as a generic function's body asserts are.
    prot fn _eval_asserts(self, d: *Decl, at: SourceRange) {
        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return
        }

        var *pir?  = self.ir
        var own_ir = EmitIR(self._cg)
        if pir == &null {
            pir = &own_ir
        }

        var open = false
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *sa? = DeclFacts::eval_assert_of(*dc->dc_decls.get(i))
            if sa == &null {
                continue
            }

            if !open {
                self._cg->out()->spell(
                    at,
                    "static void " + LowerTargets::eval_asserts() + "() noexcept {",
                )

                open = true
            }

            pir->emit(unwrap!(sa) as *Stmt)
        }

        if open {
            self._cg->out()->spell(at, "}")
        }
    }

    /// # The destructive-move trait

    /// Sema's `destructive` answer for a record body (plan_dm_fact).
    prot fn _dm_fact(self, d: *Decl?) -> Declarations::DestructiveFact {
        return plan_dm_fact(d)
    }

    /// `d` is a class template's body (its primary or a partial
    /// specialization) that the trait can name (Speller::global_nameable).
    priv fn _dm_nameable(self, d: *Decl) -> bool {
        return isa<Declarations::ClassDecl>(d) && Speller::global_nameable(d)
    }

    /// The family selects its body by a `requires` clause (_spec_tag), which
    /// a specialization of the trait cannot mirror: every body of it then
    /// answers through its own member, and the primary's specialization
    /// calls the member of whichever body C++ selected.
    priv fn _dm_by_member(self, d: *Decl?) -> bool {
        return DeclFacts::decl_generic_params(d).size() > 0 && self._spec_tag(d) >= 0
    }

    /// The body's answer as its member computes it, or "" when the member
    /// is not written: a generic body whose answer is the instance's
    /// (Unknown) or whose family answers by member. For Unknown, the
    /// conjunction ClassLifecycle computes per instance (its file header,
    /// destructive), over C++'s view of the same parts: MOVE, a non-trivial
    /// destructor, not polymorphic, destructible, and every base and
    /// by-value field trivially destroyed or destructive itself.
    prot fn _dm_member_value(self, d: *Decl?) -> string {
        if !self._dm_nameable(unwrap!(d)) || DeclFacts::decl_generic_params(d).size() == 0 {
            return ""
        }

        var fact = self._dm_fact(d)
        if fact != Declarations::DestructiveFact::Unknown && !self._dm_by_member(d) {
            return ""
        }

        if fact == Declarations::DestructiveFact::Yes {
            return "true"
        }

        if fact != Declarations::DestructiveFact::Unknown {
            return "false"
        }

        var dm = "::" + LowerTargets::dm_trait()
        var r  = self._spell->leaf(d)
        var s = "!__is_constructible(" + r + ", const " + r + "&) && __is_constructible(" + r + ", " + r + "&&) && !__is_trivially_destructible(" + r + ") && !__is_polymorphic(" + r + ") && __is_destructible(" + r + ")"
        var *n = cast<Declarations::ClassDecl>(unwrap!(d))
        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *e = n->derives_list.get(i)
            if is_null_addr(e) {
                continue
            }

            var b = self._spell->_type(e->base)
            s += " && (__is_trivially_destructible(" + b + ") || " + dm + "<__remove_cv(" + b + ")>)"
        }

        var fields = DeclFacts::decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            // Its type has no name to ask; the answer stays false.
            if f->is_anonymous_union {
                return "false"
            }

            var ft = "decltype(" + self._spell->leaf(f) + ")"
            s += " && (__is_trivially_destructible(" + ft + ") || " + dm + "<__remove_cv(" + ft + ")>)"
        }

        return s
    }

    /// The member _dm_member_value describes, last in the class: public,
    /// since the trait's specialization outside the class calls it. A
    /// static member function, because a static data member's initializer
    /// is not a complete-class context and a field's type cannot always be
    /// spelled outside the class.
    priv fn _dm_member(self, d: *Decl, cur_access: u8, at: SourceRange) -> u8 {
        var v = self._dm_member_value(d)
        if v.size() == 0 {
            return cur_access
        }

        var acc = self._access(cur_access, vis_pub(), false, at)
        self._cg->out()->spell(
            at,
            "static constexpr bool " + LowerTargets::dm_trait_member() + "() noexcept { return " + v + "; }",
        )

        return acc
    }

    /// `<T, Ts...>` for a primary, `<T*>` for a partial specialization: the
    /// arguments the trait's specialization names the body at.
    priv fn _dm_args(self, d: *Decl?) -> string {
        if Speller::is_record_spec(d) {
            return self._spell->spec_suffix(d)
        }

        var gps = Speller::template_params(d)
        var s   = "<"
        for var i: usize = 0; i < gps.size(); ++i {
            if i > 0 {
                s += ", "
            }

            s += self._spell->tparam_name(gps[i], d)
            if gps[i]->is_pack {
                s += "..."
            }
        }

        return s + ">"
    }

    /// `d`'s specialization of the trait is written ahead of every
    /// definition: a class Sema calls destructive that is declared at
    /// namespace scope and is neither generic nor a specialization, so its
    /// answer needs nothing of its definition. A template that a record's
    /// definition instantiates may ask it for a class that is not defined
    /// yet (`class Node { var kids: Stack<Node> }`: `Stack<Node>::put`
    /// takes a `::__kairo_param<Node>`), and a specialization after that
    /// use is ill-formed.
    priv fn _dm_ahead(self, d: *Decl) -> bool {
        if !self._dm_nameable(d)
            || DeclFacts::decl_generic_params(d).size() > 0
            || Speller::is_record_spec(d) {
            return false
        }

        if d->semantic_dc != &null && unwrap!(d->semantic_dc)->is_type_scope() {
            return false
        }

        return self._dm_fact(d) == Declarations::DestructiveFact::Yes
    }

    /// The trait's specialization for a class _dm_ahead names, after a
    /// declaration of the class; inside macro guard `g` unless it is ""
    /// (InterfaceEmitter::_cycle_guard).
    priv fn _dm_spec_ahead(self, d: *Decl?, const g: string) {
        if !self._dm_ahead(unwrap!(d)) {
            return
        }

        self._guard_open(g)
        self._wrapped(
            d,
            fn () {
                self._cg->out()->spell(
                    self._at(d),
                    "class " + self._spell->leaf(d) + ";",
                )
            },
        )

        self._cg->out()->spell(
            self._at(d),
            "template <> inline constexpr bool " + LowerTargets::dm_trait() + "<" + self._spell->qual_name(
                d,
            ) + "> = true;",
        )

        self._cg->out()->brk()
        if AttrFacts::is_relocatable(d) {
            self._cg->out()->spell(
                self._at(d),
                "template <> inline constexpr bool " + LowerTargets::value_form_trait() + "<" + self._spell->qual_name(
                    d,
                ) + "> = true;",
            )

            self._cg->out()->brk()
        }

        self._guard_close(g)
    }

    /// The trait's specializations for `d` and the records nested in it,
    /// at global scope after its definition (before any use, which needs
    /// the complete type). True for a class Sema calls destructive; the
    /// member's answer for a body that has one; false for a partial or
    /// explicit specialization that is not, so a specialization of its
    /// primary does not answer for it.
    priv fn _dm_specs(self, d: *Decl?) {
        var *dc? = Speller::dc_of(d)
        if dc != &null {
            for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                var *nd = *dc->dc_decls.get(i)
                if is_null_addr(nd) || !isa<Declarations::ClassDecl>(nd) || Speller::rep(nd) != nd {
                    continue
                }

                self._dm_specs(nd)
            }
        }

        if !self._dm_nameable(unwrap!(d)) {
            return
        }

        var dm   = LowerTargets::dm_trait()
        var fact = self._dm_fact(d)
        var gen  = DeclFacts::decl_generic_params(d).size() > 0
        var spec = Speller::is_record_spec(d)
        var x    = self._trait_arg(d)
        var v    = ""

        // A `@relocatable` record keeps the by-value form as a parameter
        // (`::__kairo_vf`), said beside the trait and as early.
        if AttrFacts::is_relocatable(d) && !self._dm_ahead(unwrap!(d)) && (gen || !spec) {
            self._trait_spec(d, LowerTargets::value_form_trait(), "true")
        }

        if !gen {
            // A class, or an explicit specialization, which outranks any
            // partial specialization of the trait for its primary.

            if fact == Declarations::DestructiveFact::Yes {
                // Written ahead of the definitions (_dm_spec_ahead).
                if self._dm_ahead(unwrap!(d)) {
                    return
                }

                v = "true"
            } else if spec {
                v = "false"
            }
        } else if self._dm_by_member(d) {
            if spec {
                return
            }

            v = x.copy() + "::" + LowerTargets::dm_trait_member() + "()"
        } else if self._dm_member_value(d).size() > 0 {
            v = x.copy() + "::" + LowerTargets::dm_trait_member() + "()"
        } else if fact == Declarations::DestructiveFact::Yes {
            v = "true"
        } else if spec {
            v = "false"
        }

        if v.size() == 0 {
            return
        }

        self._trait_spec(d, dm, v)
    }

    /// The record `d` as a variable template's argument at global scope:
    /// its qualified name, then a specialization's pattern or a generic
    /// body's own parameters (_dm_args).
    priv fn _trait_arg(self, d: *Decl?) -> string {
        if DeclFacts::decl_generic_params(d).size() > 0 {
            return self._spell->qual_name(d) + self._dm_args(d)
        }

        return self._spell->qual_name(d) + self._spell->spec_suffix(d)
    }

    /// `template <..> inline constexpr bool trait<d's body> = v;` at global
    /// scope: an explicit specialization, or a partial one over a generic
    /// body's own head.
    priv fn _trait_spec(self, d: *Decl?, const trait: string, const v: string) {
        var head = if (DeclFacts::decl_generic_params(d).size() > 0) => (self._spell->record_head(
                       d,
                   ))
                   else => "template <> "
        self._cg->out()->spell(
            self._at(d),
            head + "inline constexpr bool " + trait + "<" + self._trait_arg(d) + "> = " + v + ";",
        )

        self._cg->out()->brk()
    }

    /// `__kairo_zst_mark<d> = true` for `d` and each type nested in it that
    /// _zst_marked names, at global scope after the definition, so a record
    /// that cannot be zero-sized is spelled as it would be without the rule.
    /// One global scope cannot name keeps the mark in its body.
    priv fn _zst_marks(self, d: *Decl?) {
        var *dc? = Speller::dc_of(d)
        if dc != &null {
            for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                var *nd = *dc->dc_decls.get(i)
                if is_null_addr(nd) || !self._is_type(nd) || Speller::rep(nd) != nd {
                    continue
                }

                self._zst_marks(nd)
            }
        }

        if d != &null && zst_marked(d) && Speller::global_nameable(unwrap!(d)) {
            self._trait_spec(d, LowerTargets::zst_mark(), "true")
        }
    }

    /// LowerTargets::cxx_heap_pick's declaration for each record a generic
    /// body's `@cxx::new` / `@cxx::delete` may meet, at global scope after
    /// the definitions (a nested type is named through its owner's). `auto`
    /// keeps the return type's `::` away from a requires clause.
    priv fn _cxx_heap_marks(self) {
        for var d: *Decl in self._plan->heap_records {
            var head = if (DeclFacts::decl_generic_params(
                           d,
                       ).size() > 0) => (self._spell->record_head(d))
                       else => ""
            var x = self._trait_arg(d)
            self._cg->out()->spell(
                self._at(d),
                head + "auto " + LowerTargets::cxx_heap_pick() + "(::" + LowerTargets::cxx_heap_key() + "<" + x + ">*, int) -> ::" + LowerTargets::cxx_heap_as() + "<::" + LowerTargets::cxx_heap() + "<" + x + ">>;",
            )

            self._cg->out()->brk()
        }
    }

    /// The class of `d` gets a memberwise constructor (_memberwise_ctor).
    priv fn _writes_memberwise(self, d: *Decl?) -> bool {
        if d == &null || isa<Declarations::UnionDecl>(d) {
            return false
        }

        var *s? = dyn_cast<Declarations::StructDecl>(d)
        if s != &null && s->is_adt_payload {
            return false
        }

        return (s != &null && self._spell->declares_ctor(d))
            || self._is_eval_value(d)
            || DeclFacts::record_keeps_unset(d)
    }

    /// An object of class `d` can be a generic value argument: a constructor is
    /// `eval` and every field public (ValueSlot::structural). Sema ran the
    /// constructor, and the argument is spelled field by field.
    priv fn _is_eval_value(self, d: *Decl?) -> bool {
        if !isa_and_present<Declarations::ClassDecl>(d) || !self._spell->declares_ctor(d, true) {
            return false
        }

        var fields = DeclFacts::decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var vis = f->visibility
            if vis == VisibilityKind::None {
                vis = default_visibility_of(f)
            }

            if vis != VisibilityKind::Public {
                return false
            }
        }

        return true
    }

    /// A type the plan defines here may be zero-sized or holds a member the
    /// zero-sized helpers store: they are written.
    priv fn _needs_zst(self) -> bool {
        return self._defines_any(
            fn (d: *Decl?) -> bool {
                return zst_decl_uses_helpers(d)
            },
            false,
        )
    }

    /// A type the plan defines here has a memberwise constructor.
    priv fn _needs_later(self) -> bool {
        return self._defines_any(
            fn (d: *Decl?) -> bool {
                return self._writes_memberwise(d)
            },
            false,
        )
    }

    /// _type_any of a type the plan puts in this text; with `written`, one
    /// this text defines (`defines`), not one it includes.
    prot fn _defines_any(self, want: fn(*Decl?) -> bool, written: bool) -> bool {
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier == PlanTier::Definitions
                && e->scope == &null
                && e->witness == &null
                && e->eval_item == &null
                && (!written || self.defines(e))
                && self._type_any(e->decl, want) {
                return true
            }
        }

        return false
    }

    /// `want` holds of `d` or of a type nested in it: a record's definition
    /// writes its nested types inside it, so the plan has no entry for one.
    priv fn _type_any(self, d: *Decl?, want: fn(*Decl?) -> bool) -> bool {
        if want(d) {
            return true
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if !is_null_addr(nd)
                && self._is_type(nd)
                && Speller::rep(nd) == nd
                && self._type_any(nd, want) {
                return true
            }
        }

        return false
    }

    /// A record family's trait needs the preamble's primary in this stream:
    /// one of the records the plan defines has a specialization.
    priv fn _needs_dm_trait(self) -> bool {
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Definitions
                || e->scope != &null
                || e->witness != &null
                || e->eval_item != &null {
                continue
            }

            if self._dm_any(e->decl) {
                return true
            }
        }

        return false
    }

    priv fn _dm_any(self, d: *Decl?) -> bool {
        if d == &null || !isa<Declarations::ClassDecl>(d) {
            return false
        }

        if self._dm_fact(d) != Declarations::DestructiveFact::No
            || Speller::is_record_spec(d)
            || self._dm_by_member(d) {
            return true
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if !is_null_addr(nd) && Speller::rep(nd) == nd && self._dm_any(nd) {
                return true
            }
        }

        return false
    }
}
