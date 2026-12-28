/// --- The Kairo Project ---------------- Codegen/Interface/Functions.k --- ///
///
///   InterfaceEmitter, part: functions and instances. Method, free function
///   and namespace-scope variable declarations, extension scopes and their
///   forwarders, parameter lists, and the explicit instantiations of tier 3
///   (`template class X<A>;` in the home TU, `extern template` elsewhere) with
///   the asserts that check an instance's layout.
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

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::{
    AdtShape,
    InstanceEntry,
}
import AST::DeclFacts
import AST::EnumNiche::adt_niche_payload_variant
import AST::Kind::DeclKind::DeclKind
import AST::LangItems::{
    LangMembers,
    LowerTargets,
    hex32,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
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
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    PointerType,
    TypeExpr,
}
import AST::OperatorFacts::OperatorFacts
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Interface::Records
import Codegen::Plan::EmitPlan::{
    ExtScope,
    PlanEntry,
    PlanMode,
    plan_under_duck,
}
import Codegen::Plan::Visitors::{
    generator_elem,
    generator_push_form,
    generator_yields_address,
}
import Codegen::Spell::Spell::{
    Speller,
    vis_pub,
}
import Location::SourceRange::SourceRange
import Sema::Type::PanicSets::panic_fnv64
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend InterfaceEmitter {
    /// # Functions

    /// A method declaration inside its class. `self` is dropped (it is
    /// `this`); a function without `self` is `static`.
    prot fn _method_decl(self, m: *Declarations::FunctionDecl, owner: *Decl) -> string {
        var s       = self._spell->template_head(m)
        var is_ctor = self._is_ctor(m, owner)
        // One spelling, computed once. `op delete` comes back from leaf() as
        // `~Owner` already, so the leading `~` IS the destructor test: there
        // is no second place that knows how a destructor is named.
        var nm      = self._spell->decl_leaf(m)
        var is_dtor = m->is_operator && nm.data()[0] == ('~' as u8)
        // `op as` spells `operator T`; C++ gives a conversion no return type.
        // An extension's is a named static member with an ordinary one.
        var is_conv = m->is_operator
            && OperatorFacts::single_kind(m) == TokenKind::KwAs
            && DeclFacts::decl_extension_of(m) == &null
        var is_method = m->is_method()

        // Standard attributes before every decl-specifier, as _free_fn_text:
        // `virtual [[noreturn]]` appertains to the type and clang rejects it.
        if m->panic_result != &null { // Compiler/Spec/Panic.md#the-c-view, as _free_fn_text.
            s += "[[nodiscard]] "
        }

        if m->is_noreturn {
            s += "[[noreturn]] "
        }

        // An explicit specialization takes no storage class: it is static
        // as its primary is ([temp.expl.spec]/2).
        if !is_method && !is_ctor && !is_dtor && !Speller::is_fn_spec(m) {
            s += "static "
        }

        if m->abi == Declarations::AbiKind::Virtual
            || m->abi == Declarations::AbiKind::Override
            || m->body_kind == Declarations::FnBodyKind::Virtual {
            s += "virtual "
        }

        s += self._spell->fn_attrs(m)
        // Compiler/Spec/Eval.md#eval-fn: an eval fn runs at compile time only. `consteval` is
        // implicitly inline, so EmitPlan makes its body visible as it does
        // an `inline` one's.
        if m->is_eval() {
            s += "consteval "
        } else if m->is_constexpr() {
            s += "constexpr "
        }

        if is_ctor {
            s += self._spell->leaf(owner)
        } else if is_dtor || is_conv {
            s += nm
        } else {
            s += self._spell->declared_return(m, owner)
            s += " "
            s += nm + self._spell->spec_suffix(m)
        }

        var tagged = is_ctor && self._spell->tagged_transfer(m, owner)
        var params = self._params(m, false, &null, owner, true)
        s += "("
        if tagged {
            s += Speller::transfer_tag() + ", "
        }

        s += params
        s += ")"
        if is_method && m->is_const() {
            s += " const"
        }

        if m->no_unwind {
            s += " noexcept"
        }

        // A generic record's member `requires`, so the record's
        // explicit instantiation leaves the member out where it fails.
        s += self._spell->member_requires(m, owner)
        if m->abi == Declarations::AbiKind::Override || m->overrides_virtual {
            s += " override"
        }

        s += self._body_suffix(m)
        s += ";"
        if tagged {
            s = self._transfer_forwarder(m, owner, params) + " " + s
        }

        s += self._deducing_overload(m, &null, owner)

        s += self._push_method_decl(m, owner)
        return s
    }

    /// The forwarder of a tagged transfer constructor
    /// (Speller::tagged_transfer), defined in the class: the constructor
    /// every caller names. It comes first, so it is the declaration on the
    /// constructor's name, where the Sema agreement pass looks for the
    /// callee Kairo chose.
    priv fn _transfer_forwarder(self,
                                m:            *Declarations::FunctionDecl,
                                owner:        *Decl,
                                const params: string) -> string {
        var leaf = self._spell->leaf(owner)
        var s    = LowerTargets::attr_always_inline()
        if m->is_eval() {
            s += "consteval "
        } else if m->is_constexpr() {
            s += "constexpr "
        }

        s += leaf.copy() + "(" + params + ")"
        if m->no_unwind {
            s += " noexcept"
        }

        s += " : " + leaf + "(" + Speller::transfer_tag() + "{}"
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            var nm = self._spell->param_name(p, Speller::fid_of(m))

            s += ", static_cast<decltype(" + nm + ")&&>(" + nm + ")"
        }

        return s + ") {}"
    }

    /// The push form of generator method `m` (generator_push_form),
    /// declared beside it in the class: the same name and parameters, then
    /// the loop body, returning whether the sequence ran to its end.
    /// Always inlined: it exists to become its caller's loop.
    priv fn _push_method_decl(self, m: *Declarations::FunctionDecl, owner: *Decl) -> string {
        if !generator_push_form(m, self._cg->instances) {
            return ""
        }

        var s = self._spell->template_head(m) + LowerTargets::attr_always_inline()
        if !m->is_method() {
            s += "static "
        }

        s += "inline bool " + self._spell->decl_leaf(m) + "("
        var ps = self._params(m, false, &null, owner, false)
        if ps.size() > 0 {
            ps += ", "
        }

        s += ps + self._push_sink(m, owner) + ")"
        if m->is_method() && m->is_const() {
            s += " const"
        }

        s += " noexcept" + self._spell->member_requires(m, owner) + ";"
        return s
    }

    /// The push form's last parameter, `::__kairo_each<T> __kairo_f`.
    prot fn _push_sink(self, f: *Declarations::FunctionDecl, scope: *Decl?) -> string {
        return "::" + LowerTargets::gen_each() + "<" + self._spell->_type(
            generator_elem(f),
            &null,
            scope,
        ) + "> " + LowerTargets::gen_sink()
    }

    /// The push form of free generator `f`, or of an extension's, declared
    /// after `f`'s own declaration (_push_method_decl).
    priv fn _push_free_decl(self,
                            f:   *Declarations::FunctionDecl,
                            ext: *Declarations::ExtensionDecl?) -> string {
        if !generator_push_form(f, self._cg->instances) {
            return ""
        }

        var s = self._spell->template_head(f) + LowerTargets::attr_always_inline()
        if ext != &null {
            s += "static "
        }

        s += "inline bool " + self._fn_name(f) + "("
        var ps = self._params(f, ext != &null, ext, &null, false)
        if ps.size() > 0 {
            ps += ", "
        }

        return s + ps + self._push_sink(f, &null) + ") noexcept;"
    }

    /// The `operator[]` forwarders C++ code reaches a split subscript's named
    /// forms through (Speller::subscript_forwarded decides which forms get
    /// one), declared beside them; EmitIR::_subscript_forwarder_def defines
    /// each beside its form's definition, where every type the signature
    /// names is complete.
    prot fn _subscript_forwarders(self,
                                  d:          *Decl,
                                  methods:    FrozenList<*Declarations::FunctionDecl>,
                                  cur_access: u8,
                                  at:         SourceRange) -> u8 {
        var acc = cur_access
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || !self._spell->subscript_forwarded(m) {
                continue
            }

            var s = ""
            if m->is_constexpr() {
                s += "constexpr "
            }

            s += self._spell->declared_return(m, d) + " operator[]("
            s += self._params(m, false, &null, d, false)
            s += ")"
            if m->is_const() {
                s += " const"
            }

            if m->no_unwind {
                s += " noexcept"
            }

            s += self._spell->member_requires(m, d)
            s += ";"
            acc = self._access(acc, self._cxx_vis(m), false, at)

            self._cg->out()->spell(at, s)
        }

        return acc
    }

    /// The members C++ code ranges over and reads record `d` through
    /// (Compiler/Spec/Interop.md), public and named by no Kairo
    /// declaration: over each iteration `op in` (Speller::range_begin_of) a
    /// `begin()` of its constness and an `iterator` / `const_iterator` alias
    /// (unless `d` declares that name), and one `end()`; over a `c_ptr` /
    /// `c_ptr_mutable` (Speller::data_forwarded) a `data()`. EmitIR defines
    /// `begin()` and `data()` beside the member each calls; `end()` only
    /// makes the sentinel, so it is defined here.
    prot fn _protocol_members(self,
                              d:          *Decl,
                              methods:    FrozenList<*Declarations::FunctionDecl>,
                              cur_access: u8,
                              at:         SourceRange) -> u8 {
        var acc  = cur_access
        var ends = false
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) {
                continue
            }

            var cq = if (m->is_const()) => (" const") else => ""
            if self._spell->range_begin_of(m) {
                acc = self._access(acc, vis_pub(), false, at)
                var it = self._spell->range_iter_type(
                    m,
                    generator_yields_address(m),
                    d,
                )

                var alias = LangMembers::cxx_iterator(m->is_const())
                if !Speller::declares_named(
                    OperatorFacts::record_scope(m),
                    alias,
                    true,
                ) {
                    self._cg->out()->spell(
                        at,
                        "using " + alias + " = " + it + ";",
                    )
                }

                self._cg->out()->spell(
                    at,
                    it + " " + LangMembers::cxx_begin() + "()" + cq + " noexcept;",
                )

                if !ends {
                    self._cg->out()->spell(
                        at,
                        "::" + LowerTargets::gen_end() + " " + LangMembers::cxx_end() + "() const noexcept { return {}; }",
                    )

                    ends = true
                }
            } else if self._spell->data_forwarded(m) {
                acc = self._access(acc, vis_pub(), false, at)
                self._cg->out()->spell(
                    at,
                    self._spell->declared_return(
                        m,
                        d,
                    ) + " " + LangMembers::cxx_data() + "()" + cq + " noexcept;",
                )
            }
        }

        return acc
    }

    /// `extern T const x;`. Always `extern`, own globals included: a
    /// namespace-scope `const` has external linkage in C++ only when an
    /// `extern` declaration precedes its definition, and a `pub const` has to
    /// be reachable from every module that imports it.
    priv fn _global_var_decl(self, v: *Declarations::VariableDecl) {
        self._cg->out()->spell(
            self._at(v),
            "extern " + self._spell->global_var(v) + ";",
        )
    }

    prot fn _free_fn_decl(self,
                          f:   *Declarations::FunctionDecl,
                          ext: *Declarations::ExtensionDecl?) {
        // A definition of a C++-declared function: the header declares it.
        if Speller::defines_foreign(f) {
            return
        }

        // A namespace-scope default argument names its thunk at the point of
        // declaration, and the thunk is placed after `f`: declare it first.
        if ext == &null && Speller::template_params(f).size() == 0 {
            for var i: usize = 0; i < f->params.size(); ++i {
                var *p = f->params[i]
                if is_null_addr(p) || self._default_arg(f, i).size() == 0 {
                    continue
                }

                var *th = cast<Declarations::FunctionDecl>(
                    unwrap!(p->default_thunk),
                )

                self._cg->out()->spell(
                    self._at(f),
                    self._free_fn_text(th, &null),
                )
            }
        }

        if ext == &null && self._spell->c_carried(f) {
            self._cg->out()->spell(
                self._at(f),
                "namespace " + LowerTargets::c_ns() + " { " + self._free_fn_text(
                    f,
                    &null,
                    true,
                ) + " }",
            )
        }

        self._spell->each_form(
            &null,
            f,
            fn () { self._cg->out()->spell(self._at(f), self._free_fn_text(f, ext)) },
        )
    }

    /// What follows the declaration of `d`, an `ffi "c"` function, once every
    /// record is defined: Speller::c_plain_check, and for a carried one C
    /// defines (Speller::c_carried) the body that calls the C symbol. Inlined
    /// at every call, so a call of it is the call of the symbol.
    prot fn _c_companion(self, d: *Decl) {
        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        if f == &null {
            return
        }

        var s = self._spell->c_plain_check(f)
        if !f->has_body() && self._spell->c_carried(f) {
            s += LowerTargets::attr_always_inline() + "inline "
            s += self._declared_return(f) + " " + self._fn_name(f) + "("
            s += self._params(f, false, &null, &null, false, true) + ")"
            s += if (f->no_unwind) => (" noexcept ") else => " "
            s += self._spell->c_forward(
                f,
                LowerTargets::c_ns() + "::" + self._fn_name(f),
                true,
            )
        }

        if s.size() == 0 {
            return
        }

        self._run_close()
        self._wrapped(d, fn () { self._cg->out()->spell(self._at(f), s) })
    }

    /// A function declaration. With `ext`, an extension member: a static
    /// member of its scope, its receiver an explicit first parameter
    /// (`Self*` / `const Self*`), its template head the merged one (the
    /// extension's, then its own). `c_symbol`: the C symbol of a carried
    /// `f` instead, with the carriers (Speller::c_carried).
    priv fn _free_fn_text(self,
                          f:        *Declarations::FunctionDecl,
                          ext:      *Declarations::ExtensionDecl?,
                          c_symbol: bool = false) -> string {
        var s = self._spell->template_head(f)
        // An extension member is a static member of its scope struct, and a
        // class member cannot have a language linkage.
        if c_symbol {
            s += Speller::c_linkage(f)
        } else if ext == &null {
            s += self._spell->own_linkage(f)
        }

        // The standard attributes lead the decl-specifiers: after `static`,
        // or after a GNU `__attribute__((noinline))` from fn_attrs, clang
        // reads one as appertaining to the type and rejects it ("'nodiscard'
        // attribute cannot be applied to types").
        if f->is_noreturn {
            s += "[[noreturn]] "
        }

        // A panic result is the error (Compiler/Spec/Panic.md#the-c-view): a C++ caller that drops
        // it drops the error with it.
        if f->panic_result != &null {
            s += "[[nodiscard]] "
        }

        // of a carried function C defines, the attributes are its symbol's
        if c_symbol || ext != &null || f->has_body() || !self._spell->c_carried(f) {
            s += self._spell->fn_attrs(f)
        }

        if ext != &null && !Speller::is_fn_spec(f) { // a specialization is static as its primary is.
            s += "static "
        }

        s += Speller::compile_time_kw(f)
        var carrier = if c_symbol => (self._spell->c_result_carrier(f)) else => ""
        s += if (carrier.size() > 0) => (carrier) else => self._declared_return(f)
        s += " "
        s += self._fn_name(f) + self._spell->spec_suffix(f)
        s += "("
        s += self._params(
            f,
            ext != &null,
            ext,
            &null,
            !c_symbol && ext == &null && Speller::template_params(f).size() == 0,
            false,
            c_symbol,
        )

        s += ")"
        if f->no_unwind {
            s += " noexcept"
        }

        s += ";"
        if c_symbol {
            return s
        }

        s += self._deducing_overload(f, ext, &null)
        s += self._push_free_decl(f, ext)
        return s
    }

    /// `f`'s deducing overload, declared (Speller::deducing_overloads);
    /// EmitIR defines it after `f`'s body.
    priv fn _deducing_overload(self,
                               f:     *Declarations::FunctionDecl,
                               ext:   *Declarations::ExtensionDecl?,
                               owner: *Decl?) -> string {
        var all = self._spell->deducing_overloads(f, ext, owner, "", false)
        var s   = ""
        for var i: usize = 0; i < all.size(); ++i {
            s += " " + all[i]
        }

        return s
    }

    /// # Extension scopes

    /// `struct __kairo_ext_X { static ...; };`, every member declared, then
    /// the operator forwarders. Inside the scope's namespace wrapper. All
    /// members are public: Kairo's visibility is AccessCheck's, not C++
    /// access control's, and the struct must be one text everywhere.
    priv fn _scope_def(self, sc: *ExtScope) {
        var at = self._at(sc->anchor)
        self._cg->out()->spell(at, "struct " + sc->name + " {")
        // Specializations after every primary (as _record_def's members).
        var n = sc->members.size()
        for var k: usize = 0; k < n * 2; ++k {
            var *m = sc->members[k % n]
            if Speller::is_fn_spec(m) != (k >= n) {
                continue
            }

            self._spell->each_form(
                &null,
                m,
                fn () {
                    self._cg->out()->spell(
                        self._at(m),
                        self._free_fn_text(m, sc->exts[k % n]),
                    )
                },
            )
        }

        self._cg->out()->spell(at, "};")
        self._cg->out()->brk()
        for var i: usize = 0; i < sc->members.size(); ++i {
            var *m = sc->members[i]
            if !m->is_operator {
                continue
            }

            self._forwarder(sc, m, sc->exts[i])
        }
    }

    /// `t` may be an operand of a C++ operator overload: anything but a
    /// builtin number/bool/char, a lane vector, a pointer, a raw function
    /// pointer, or an array of those. Unknown or dependent types count as
    /// yes, as before.
    priv fn _forwardable_operand(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return true
        }

        var *c? = canon_unqual(t->canonical)
        while c != &null && isa<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(c)->element)
        }

        if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
            return true
        }

        if isa<BuiltinType>(c) {
            return cast<BuiltinType>(c)->lang_decl != &null
        }

        // a lane vector is the backend's own vector type, no class; a mask is
        // the helper record, which is one
        var *lv? = dyn_cast_if_present<LaneVectorType>(c)
        if lv != &null {
            return lv->is_mask
        }

        if isa<PointerType>(c) {
            return false
        }

        if isa<FunctionPointerType>(c) {
            return !(cast<FunctionPointerType>(c)->is_raw
                || cast<FunctionPointerType>(c)->is_unprototyped)
        }

        return true
    }

    /// Operand `p` of `f`, an operator of the generic extension `ext`
    /// with no parameters of its own, names the extension's parameters.
    /// They are the receiver's (Deduction::bind_from_extension), so the
    /// forwarder must not deduce them from `p` as well: `op ==(const self,
    /// const o: View<const T>)` on a `View<const i32>` is T := const i32 by
    /// the receiver and T := i32 by `o`, a conflict to C++ alone. A generic
    /// body's infix use of the operator is compiled through the forwarder.
    priv fn _receiver_decides(self,
                              f:   *Declarations::FunctionDecl,
                              ext: *Declarations::ExtensionDecl?,
                              p:   *Declarations::ParamDecl) -> bool {
        if f->generic_params.size() > 0
            || p->is_pack
            || DeclFacts::decl_generic_params(ext).size() == 0 {
            return false
        }

        return p->type_ != &null
            && unwrap!(p->type_)->canonical != &null
            && unwrap!(unwrap!(p->type_)->canonical)->is_dependent()
    }

    /// `inline RET operator+(X& __kairo_a0, Y __kairo_a1) { return
    /// ::N::__kairo_ext_X::__kairo_op_plus(__kairo_a0, ...); }`: the C++
    /// operator an extension operator is, for C++ callers. Kairo calls the
    /// static member directly. Every operand is forwarded as its own
    /// declared type (`static_cast<decltype(a)&&>`), so a by-value or
    /// `@move` operand moves on and an `@inout` one stays an lvalue; the
    /// postfix dummy is passed as is.
    priv fn _forwarder(self,
                       sc:  *ExtScope,
                       f:   *Declarations::FunctionDecl,
                       ext: *Declarations::ExtensionDecl?) {
        var _op = self._spell->ext_forwarder_name(f)
        if _op.size() == 0 { // `in`, `^^`, ...: no C++ operator to forward from.
            return
        }

        // C++ overloads an operator only with an operand of class or enum
        // type ([over.oper]): `extend i64 { fn op < ... }` as `operator<(
        // long, long)` is CL001E at the extension, and so is one on a lane
        // vector. Kairo never
        // calls the forwarder (it calls the static member, and a bound
        // generic the witness), and no C++ caller could reach one either.
        if !self._forwardable_operand(unwrap!(ext)->target) {
            var any = false
            for var i: usize = 0; i < f->params.size(); ++i {
                var *p = f->params[i]
                if !is_null_addr(p) && (!p->is_self) && self._forwardable_operand(p->type_) {
                    any = true
                    break
                }
            }

            if !any {
                return
            }
        }

        var fid = Speller::fid_of(f)
        var s   = self._spell->template_head(f)
        // A forwarder of an eval operator is one too: an `inline` one could
        // not pass its parameters on to a consteval call.
        var kw = Speller::compile_time_kw(f)
        s += (if (kw.size() > 0) => (kw) else => "inline ")
        s += self._spell->declared_return(f)
        s += " "
        s += _op
        s += "("
        var call       = ""
        var k:   usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            var nm = LowerTargets::forwarder_arg(k)
            if k > 0 {
                s += ", "
                call += ", "
            }

            if p->is_self {
                s += self._spell->ext_receiver(f, unwrap!(ext)) + " " + nm
                call += nm
            } else if self._receiver_decides(f, ext, p) {
                s += "typename ::" + LowerTargets::nondeduced() + "<" + self._spell->param_decl(
                    p,
                    "",
                    &null,
                    &null,
                    f,
                ) + ">::type " + nm
                call += "static_cast<decltype(" + nm + ")&&>(" + nm + ")"
            } else {
                s += self._spell->param_decl(p, nm, &null, &null, f)
                call += "static_cast<decltype(" + nm + ")&&>(" + nm + ")"
            }

            k += 1
        }

        if Speller::op_is_postfix(f) {
            var nm = LowerTargets::forwarder_arg(k)
            if k > 0 {
                s += ", "
                call += ", "
            }

            s += "int " + nm
            call += nm
        }

        // Explicit template arguments: the forwarder's own parameters are the
        // static member's, so nothing is left for deduction to choose.
        var targs = ""
        var tps   = Speller::template_params(f)
        for var i: usize = 0; i < tps.size(); ++i {
            targs += (if (i == 0) => ("<") else => ", ")
            targs += self._spell->tok_name(tps[i]->name, fid)
            if tps[i]->is_pack {
                targs += "..."
            }
        }

        if tps.size() > 0 {
            targs += ">"
        }

        s += ")"
        if f->no_unwind {
            s += " noexcept"
        }

        s += " { return " + self._scope_qual(sc) + "::" + self._spell->leaf(
            f,
        ) + targs + "(" + call + "); }"
        self._cg->out()->spell(self._at(f), s)
    }

    /// `scope`: the record whose body the declaration is in, or null
    /// (Speller::_type).
    ///
    /// `defaults`: also write each Kairo default as a C++ default argument
    /// calling its thunk. Kairo fills a default at every call it types, but a
    /// call through a `: type` parameter (`self.dyn()->sc->diag->report(..)
    /// .first(r)`) has no callee to fill from; clang resolves it per instance
    /// and needs the C++ declaration to carry the default.
    ///
    /// `named`: an `unname` parameter gets its name too, for a body that
    /// forwards it. `c_symbol`: a record is named by its carrier
    /// (Speller::c_param_carrier).
    prot fn _params(self,
                    f:         *Declarations::FunctionDecl,
                    with_self: bool,
                    ext:       *Declarations::ExtensionDecl?,
                    scope:     *Decl? = null,
                    defaults:  bool = false,
                    named:     bool = false,
                    c_symbol:  bool = false) -> string {
        var s     = ""
        var first = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self {
                if !with_self {
                    continue
                }

                if ext == &null {
                    self._ice(
                        p->range,
                        "InterfaceEmitter: `self` outside a type or extension",
                    )
                }

                if !first {
                    s += ", "
                }

                first = false
                // An extension operator is a real non-member C++ operator, and
                // [over.oper]/7 wants a class-typed parameter: the receiver is
                // `X&`. Unnamed here; EmitIR's definition names it.
                s += self._spell->ext_receiver(f, unwrap!(ext))
                if !f->is_operator { // just the type for an operator; EmitIR names it.
                    s += " " + LowerTargets::ext_receiver_name()
                }

                continue
            }

            if !first {
                s += ", "
            }

            first = false
            var nm = ""
            if named || !p->unname {
                nm = self._spell->param_name(p, Speller::fid_of(f))
            }

            var csp = if c_symbol => (self._spell->c_param_carrier(f, p)) else => ""
            if csp.size() == 0 {
                csp = self._c_param_spelling(f, p)
            }

            if csp.size() > 0 {
                s += csp
                if nm.size() > 0 {
                    s += " " + nm
                }
            } else {
                s += self._spell->param_decl(p, nm, &null, scope, f)
            }

            if defaults {
                s += self._default_arg(f, i)
            }
        }

        // C++ distinguishes postfix `++`/`--` from prefix by an unnamed `int`
        // parameter. Kairo says `op r++`, so the dummy is invented here.
        if Speller::op_is_postfix(f) {
            if !first {
                s += ", "
            }

            s += "int"
        }

        return s
    }

    /// The C type a bodiless FFI declaration's value parameter `p` was
    /// written with (`ctypes::long` is `signed long`), or "" to spell it
    /// from its Kairo type. Only a Kairo-written declaration carries one
    /// (TypeResolve::_ffi_c_type_spellings): the C library's own
    /// declaration of the function must agree with it in C++.
    priv fn _c_param_spelling(self,
                              f: *Declarations::FunctionDecl,
                              p: *Declarations::ParamDecl) -> string {
        if f->is_imported() || f->has_body() {
            return ""
        }

        return Speller::cxx_param_spelling(f, p)
    }

    /// `f`'s declared return, or the C type a bodiless FFI declaration's
    /// result was written with, as _c_param_spelling.
    priv fn _declared_return(self, f: *Declarations::FunctionDecl) -> string {
        if !f->is_imported()
            && !f->has_body()
            && f->panic_result == &null
            && !f->is_noreturn
            && f->cxx_return_spelling.size() > 0 {
            return f->cxx_return_spelling.copy()
        }

        return self._spell->declared_return(f)
    }

    /// ` = __kairo_default_f_x()` for parameter `i` of `f` when it is the
    /// declaration that wrote a Kairo default (a redeclaration repeating a C++
    /// default is an error, so only the writer's link carries it). Empty
    /// when a later parameter has none: C++ rejects a gap, and a call that
    /// fills it is Kairo's, as before. Empty for a parameter CallLowering
    /// stamped no_backend_default.
    priv fn _default_arg(self, f: *Declarations::FunctionDecl, i: usize) -> string {
        var *p = f->params[i]
        if p->default_thunk == &null
            || !p->default_thunk_home
            || p->is_pack
            || p->no_backend_default {
            return ""
        }

        for var k: usize = i + 1; k < f->params.size(); ++k {
            var *q = f->params[k]
            if is_null_addr(q) || q->is_pack {
                continue
            }

            if q->default_thunk == &null && !q->has_default {
                return ""
            }
        }

        var *th   = cast<Declarations::FunctionDecl>(unwrap!(p->default_thunk))
        var fid   = Speller::fid_of(f)
        var targs = ""
        var tps   = Speller::template_params(th)
        for var j: usize = 0; j < tps.size(); ++j {
            targs += (if (j == 0) => ("<") else => ", ")
            targs += self._spell->tok_name(tps[j]->name, fid)
            if tps[j]->is_pack {
                targs += "..."
            }
        }

        if tps.size() > 0 {
            targs += ">"
        }

        return " = " + self._spell->leaf(th) + targs + "()"
    }

    prot fn _fn_name(self, f: *Declarations::FunctionDecl) -> string {
        return self._spell->decl_leaf(f)
    }

    priv fn _body_suffix(self, f: *Declarations::FunctionDecl) -> string {
        match f->body_kind {
            case Declarations::FnBodyKind::Virtual {
                return " = 0"
            } case Declarations::FnBodyKind::Delete {
                return " = delete"
            } case Declarations::FnBodyKind::Default {
                return " = default"
            } default {
                return ""
            }
        }
    }

    /// # Tier 3

    /// `template class X<A>;` in the home TU, `extern template ...` elsewhere.
    /// A function instance spells its signature with the args substituted.
    priv fn _instantiation(self, e: *PlanEntry) {
        var *d?  = e->decl
        var *ie? = e->inst
        // An instance over a value C++ computes (`Buf<twice(1)>`, Compiler/Spec/Eval.md
        // 0.2) may be the very specialization another spelling names
        // (`Buf<2>`), and C++ rejects two explicit instantiations of one: no
        // line; it is instantiated implicitly where used (its bodies are
        // visible, as every template's are).
        for var i: usize = 0; i < unwrap!(ie)->args.size(); ++i {
            var *v? = dyn_cast<TypeExpr>(unwrap!(ie)->args[i])
            if v != &null && v->is_computed() {
                self._dm_instance_assert(d, ie)
                return
            }
        }

        // A record under a `<T: type>` parameter is C++-checked per instance:
        // a member body may use an operator T lacks and be an error only for
        // an instance that calls it. `template class X<A>;` instantiates
        // EVERY member, so it would reject (FrozenList<NoEq>::find, never
        // called) what C++ implicit instantiation accepts; its bodies are
        // visible in every TU, so the instance is instantiated implicitly,
        // member by member as used. No `extern template` either: it would
        // suppress that.
        if !isa_and_present<Declarations::FunctionDecl>(d) && plan_under_duck(d) {
            self._dm_instance_assert(d, ie)
            return
        }

        var s = if (e->is_home) => ("") else => "extern "
        s += "template "
        if isa_and_present<Declarations::FunctionDecl>(d) {
            var *f = cast<Declarations::FunctionDecl>(unwrap!(d))
            // A result whose set names a type parameter (Compiler/Spec/Panic.md#generic-bodies): C++
            // orders it at this instance through the alias; Sema predicted
            // the canonical result (InstanceEntry::panic_result), which the
            // line below spells. The assert says it in words before the
            // instantiation's own mismatch would.
            if unwrap!(ie)->panic_result != &null
                && f->panic_result != &null
                && (unwrap!(f->panic_result)->is_dependent()
                    || unwrap!(f->panic_result)->is_instantiation_dependent()) {
                self._cg->out()->spell(
                    self._at(d),
                    "static_assert(__is_same(" + self._spell->_type(
                        f->panic_result,
                        ie,
                    ) + ", " + self._spell->_type(
                        unwrap!(ie)->panic_result,
                    ) + "), \"C++ ordered this instance's panic set differently from Kairo\");",
                )
            }

            s += self._ret_subst(f, ie)
            // The declarator-id is parenthesized, always: after a
            // class-template return, `Cell<double> ::test::f<...>` lexes as
            // ONE nested-name-specifier, so clang looks for a member `test`
            // inside Cell<double> ("no member named 'test'", "does not refer
            // to a function template"). `long (::test::get<long>)(...)` is
            // equally valid, so there is no case to special.
            s += " ("
            s += self._spell->qual_name(d)
            s += self._spell->instance_args(ie)
            s += ")("
            // An extension member's receiver is a real first parameter; a
            // method's `self` is `this` and has no slot.
            var *ext? = DeclFacts::decl_extension_of(d)
            var first = true
            for var i: usize = 0; i < f->params.size(); ++i {
                var *p = f->params[i]
                if is_null_addr(p) {
                    continue
                }

                if p->is_self && ext == &null {
                    continue
                }

                // A pack this instance binds to no element spells no
                // parameter, and takes no separator.
                var one = if (p->is_self) => (self._spell->ext_receiver(
                              f,
                              unwrap!(ext),
                              ie,
                          ))
                          else => self._spell->param_decl(p, "", ie, &null, f)
                if one.size() == 0 {
                    continue
                }

                if !first {
                    s += ", "
                }

                first = false
                s += one
            }

            s += ")"
            // A const member template's instantiation names the const member:
            // without the qualifier it matches no declaration ("does not refer
            // to a function template"). An extension member is static.
            if ext == &null && f->is_method() && f->is_const() {
                s += " const"
            }

            s += ";"
        } else {
            var kw: string = "struct "
            if unwrap!(d)->kind == DeclKind::ClassDecl {
                kw = "class "
            }

            if unwrap!(d)->kind == DeclKind::UnionDecl {
                kw = "union "
            }

            s += kw
            s += self._spell->qual_name(d)
            s += self._spell->instance_args(ie)
            s += ";"
        }

        // The home line is where clang says the instance was "requested
        // here", so it goes at the use. Unanchored: the use's bytes are
        // taken by its own tokens, and a token that walks past them would
        // put the note on whatever comes next.
        if e->is_home && self._used_in_tu(unwrap!(ie)) {
            self._cg->out()->unanchored(true)
            self._cg->out()->spell(unwrap!(ie)->use_at, s)
            self._cg->out()->unanchored(false)
        } else {
            self._cg->out()->spell(self._at(d), s)
        }

        self._cg->out()->brk()
        self._instance_layout_asserts(d, unwrap!(ie))
        self._instance_spec_assert(d, ie, e->is_home)
        var mas = self._spell->mixin_bound_asserts(d, ie)
        for var i: usize = 0; i < mas.size(); ++i {
            self._cg->out()->spell(self._at(d), mas[i])
            self._cg->out()->brk()
        }

        if e->is_home && !isa_and_present<Declarations::FunctionDecl>(d) {
            var bas = self._spell->bound_asserts(d, ie)
            for var i: usize = 0; i < bas.size(); ++i {
                self._cg->out()->spell(self._at(d), bas[i])
                self._cg->out()->brk()
            }
        }

        // Last: the bound asserts follow the instance's own line.
        self._dm_instance_assert(d, ie)
    }

    /// The use Sema reports `ie` at (InstanceEntry::use_at) is in this TU's
    /// file. The TU that mints an instance, its home, is not always the one
    /// whose use made it live.
    priv fn _used_in_tu(self, ie: *InstanceEntry) -> bool {
        return ie->use_at.is_valid()
            && self._cg->ctx->sm->resolve_locked(ie->use_at.start).fid == (unwrap!(self._cg->tu)->fid as usize)
    }

    /// The tag of record `d`'s body when its template has a partial
    /// specialization selected by `requires`, or one whose pattern binds a
    /// type pack (LowerTargets::spec_tag): 0 for the primary, 1 + the
    /// partial's registration index; -1 when no tag is written. Only such
    /// templates carry one: any other pattern-only partial is selected by
    /// the same one-to-one structural match on both sides, while a pack
    /// pattern is ordered against the others, so the pin checks the order.
    prot fn _spec_tag(self, d: *Decl?) -> i64 {
        if !(isa_and_present<Declarations::ClassDecl>(d)
            || isa_and_present<Declarations::StructDecl>(d)
            || isa_and_present<Declarations::UnionDecl>(d)) {
            return -1
        }

        if DeclFacts::decl_generic_params(d).size() == 0 {
            return -1
        }

        var *primary? = Speller::rep(d)
        var k         = DeclFacts::decl_spec_kind(d)
        if k == Declarations::SpecKind::Partial {
            primary = DeclFacts::decl_instantiated_from(d)
            if primary == &null {
                return -1
            }
        } else if k != Declarations::SpecKind::Primary && k != Declarations::SpecKind::None {
            return -1
        }

        var unsafe *ps = unwrap!(self._cg->instances)->partials_of(unwrap!(primary))
        if ps == &null {
            return -1
        }

        var any     = false
        var at: i64 = -1
        for var i: usize = 0; i < ps->size(); ++i {
            if DeclFacts::decl_requires_clause((*ps)[i]) != &null {
                any = true
            }

            var pgs = DeclFacts::decl_generic_params((*ps)[i])
            for var j: usize = 0; j < pgs.size(); ++j {
                if !is_null_addr(pgs[j]) && pgs[j]->is_pack {
                    any = true
                }
            }

            if Speller::rep((*ps)[i]) == Speller::rep(d) {
                at = (i as i64) + 1
            }
        }

        if !any {
            return -1
        }

        if k == Declarations::SpecKind::Partial {
            return at
        }

        return 0
    }

    /// Beside an instance's explicit instantiation in its home: the body
    /// Sema selected (InstanceEntry::pattern) is the one C++ selected.
    priv fn _instance_spec_assert(self, d: *Decl?, ie: *InstanceEntry?, home: bool) {
        if !home || ie == &null || isa_and_present<Declarations::FunctionDecl>(d) {
            return
        }

        var want = self._spec_tag(d)
        if want < 0 {
            return
        }

        if ie->pattern != &null {
            want = self._spec_tag(ie->pattern)
            if want < 0 {
                return
            }
        }

        var x = self._spell->qual_name(d) + self._spell->instance_args(ie)
        self._cg->out()->spell(
            self._at(d),
            "static_assert(" + x + "::" + LowerTargets::spec_tag() + " == " + f"{want}" + "u, \"C++ selected another specialization than Kairo\");",
        )

        self._cg->out()->brk()
    }

    /// Where an instance of a class whose trait answer C++ computes
    /// (_dm_member_value) is named: Sema's answer for that instance
    /// (ClassDecl::destructive on its node), pinned, so a trait that
    /// disagrees with Sema is a compile error here, never a skipped
    /// destructor. A body with a fixed answer needs none.
    priv fn _dm_instance_assert(self, d: *Decl?, ie: *InstanceEntry?) {
        if ie == &null || ie->is_explicit || !isa_and_present<Declarations::ClassDecl>(d) {
            return
        }

        var *body? = if (ie->pattern != &null) => (ie->pattern) else => d
        if self._dm_member_value(body).size() == 0 {
            return
        }

        var want = if (self._dm_fact(ie->decl) == Declarations::DestructiveFact::Yes) => ("true")
                   else => "false"
        var x = self._spell->qual_name(d) + self._spell->instance_args(ie)
        self._cg->out()->spell(
            self._at(d),
            "static_assert(::" + LowerTargets::dm_trait() + "<" + x + "> == " + want + ", \"C++ and Kairo disagree on whether a moved-from object needs its destructor\");",
        )

        self._cg->out()->brk()
    }

    /// A type-id-tagged instance's elements (the Panic lang item, Compiler/Spec/Panic.md
    /// §1.3): `__kairo_tid<E>` specialized with the id Sema computed
    /// (InstanceEntry::type_ids). Written after tier 0, before anything can
    /// use one: a specialization after a use would be ill-formed. Each is
    /// written once per C++ TU (tid_seen; a header's guarded by its
    /// spelling's key): several instances, and a kcc include chain, share
    /// an element.
    priv fn _type_id_specs(self, d: *Decl?, ie: *InstanceEntry?) {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
        if en == &null || !en->adt_explicit_tags {
            return
        }

        var p = DeclFacts::adt_pack_param(en)
        if ie == &null {
            return
        }

        if p == usize::MAX || ie->type_ids.size() + p != ie->args.size() {
            self._ice(
                self._at(d),
                "InterfaceEmitter: a type-id-tagged instance without an id per element; EnumLayoutQuery::sweep records them",
            )
        }

        var u      = builtin_info(BuiltinKind::U32)->cxx.copy()
        var header = self._plan->mode() == PlanMode::Header
        for var i: usize = 0; i < ie->type_ids.size(); ++i {
            var key = ie->type_keys[i]
            if !self._first_in_tu(key) {
                continue
            }

            var g = LowerTargets::type_id_guard(key)
            if header {
                self._cg->out()->directive(self._at(d), "#ifndef " + g)
            }

            if header {
                self._cg->out()->directive(self._at(d), "#define " + g)
            }

            // Its Kairo name too, what the C++ view's what() prints (Compiler/Spec/Panic.md
            // §4.6): one text per element, so every TU's specialization agrees.
            var nm = if (i >= ie->type_names.size()) => ("") else => ie->type_names.get(i)->copy()
            self._cg->out()->spell(
                self._at(d),
                "template <> struct " + LowerTargets::type_id_trait() + "<" + self._spell->_type(
                    ie->args[p + i],
                ) + "> { static constexpr " + u + " value = 0x" + hex32(
                    ie->type_ids[i],
                ) + "u; " + "static constexpr const char* " + LowerTargets::type_id_name() + " = " + Speller::c_string(
                    nm,
                ) + "; };",
            )

            if header {
                self._cg->out()->directive(self._at(d), "#endif")
            }
        }
    }

    /// The address names of every instance the plan holds, a member
    /// template's included (EmitPlan::fmt_insts). Written once the records
    /// are defined: a type nested in a class (`Outer::Inner`) can be named
    /// only when `Outer` is complete. The put that reads them is
    /// instantiated at the end of the C++ TU, after this.
    prot fn _fmt_names(self) {
        for var i: usize = 0; i < self._plan->fmt_insts.size(); ++i {
            var *ie = self._plan->fmt_insts[i]
            self._fmt_name_decls(ie->primary, ie)
        }
    }

    /// An instance's deferred f-string holes' names (InstanceEntry::
    /// fmt_types, LowerTargets::fmt_name), at global scope. The text is
    /// Kairo's (TypeUtil::addr_name); C++ only keys it on the type.
    priv fn _fmt_name_decls(self, d: *Decl?, ie: *InstanceEntry?) {
        if ie == &null || ie->fmt_types.size() == 0 {
            return
        }

        var byt  = builtin_info(BuiltinKind::U8)->cxx.copy()
        var *sd? = dyn_cast_if_present<Declarations::StructDecl>(d)
        var tag = LowerTargets::fmt_name_tag(sd != &null && sd->tuple_arity > 0)
        var nst = LowerTargets::fmt_name_str()
        self._fmt_name_decl(
            d,
            "template <class T> struct " + tag + "; template <" + byt + "... C> struct " + nst + ";",
        )

        for var i: usize = 0; i < ie->fmt_types.size(); ++i {
            // a type private to its class has no name here: it goes without
            if !self._spell->type_vis_nameable(ie->fmt_types[i]) {
                continue
            }

            var *nm = ie->fmt_names.get(i)
            var txt = nst.copy() + "<"
            for var j: usize = 0; j < nm->size(); ++j {
                if j > 0 {
                    txt += ","
                }

                txt += f"{nm->data()[j] as u32}"
            }

            txt += ">"
            self._fmt_name_decl(
                d,
                txt.copy() + " " + LowerTargets::fmt_name() + "(" + tag + "<" + self._spell->value_specifier(
                    ie->fmt_types[i],
                ) + ">*, " + txt + "*);",
            )
        }
    }

    /// One of them, once in this C++ TU: clang compares a repeated function
    /// with everything declared under its name, and the interface PCH holds
    /// the instances of a whole build. The key is the whole text, since one
    /// C++ type can have two names and two types can have one.
    priv fn _fmt_name_decl(self, d: *Decl?, const s: string) {
        var key = panic_fnv64(s)
        if !self._first_in_tu(key) {
            return
        }

        var at     = self._at(d)
        var g      = LowerTargets::fmt_name_guard(key)
        var header = self._plan->mode() == PlanMode::Header
        if header {
            self._cg->out()->directive(at, "#ifndef " + g)
            self._cg->out()->directive(at, "#define " + g)
        }

        self._cg->out()->spell(at, s)
        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// The layout Sema predicted for a generic ADT's instance
    /// (InstanceEntry::adt_shape / adt_size; EnumLayoutQuery::sweep), pinned
    /// where the instance is named: C++ picks the layout itself (the
    /// specialization's constraint), so a disagreement is a hard error here
    /// instead of Sema reading a field that is not where it thinks. A
    /// niche-filled instance is its payload struct and nothing else, and is
    /// standard-layout, so it is passed and returned as its one field is.
    priv fn _instance_layout_asserts(self, d: *Decl?, ie: *InstanceEntry) {
        self._instance_zst_asserts(d, ie)
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
        if en == &null || !en->is_adt || ie->adt_shape == (AdtShape::Unknown as u8) {
            return
        }

        var x = self._spell->qual_name(d) + self._spell->instance_args(ie)
        if ie->adt_size != 0 {
            self._cg->out()->spell(
                self._at(d),
                "static_assert(sizeof(" + x + ") == " + f"{ie->adt_size}" + ");",
            )

            self._cg->out()->brk()
        }

        if ie->adt_shape != (AdtShape::NicheFilled as u8) {
            return
        }

        var *pv = en->variants[adt_niche_payload_variant(en) as usize]
        var ps = x.copy() + "::" + LowerTargets::adt_payload_type(
            self._spell->leaf(pv),
        )

        self._cg->out()->spell(
            self._at(d),
            "static_assert(sizeof(" + x + ") == sizeof(" + ps + ") && __is_standard_layout(" + x + "));",
        )

        self._cg->out()->brk()
    }

    /// The offsets Sema predicted for a record instance's wrapped fields
    /// (InstanceEntry::zst_fields / zst_offsets), pinned against the one
    /// the template computes from the fields before each
    /// (Speller::field_offsets): offsetof plus the record's answer for
    /// that field's index is where the wrapper reads its value.
    priv fn _instance_zst_asserts(self, d: *Decl?, ie: *InstanceEntry) {
        if ie->zst_fields.size() == 0 {
            return
        }

        var x  = self._spell->qual_name(d) + self._spell->instance_args(ie)
        var zk = LowerTargets::zst_offset()
        var zi = "::" + LowerTargets::zst_index()
        self._spell->quiet_offsets(self._at(d), true)
        for var i: usize = 0; i < ie->zst_fields.size(); ++i {
            var *f = ie->zst_fields[i]
            if f->semantic_dc == &null {
                continue
            }

            // the index the record's wrapper was declared with (Records.k)
            var *owner? = unwrap!(f->semantic_dc)->owner_decl()
            var fs      = DeclFacts::decl_stored_fields(owner)
            var ix      = usize::MAX
            for var k: usize = 0; k < fs.size(); ++k {
                if fs[k] == f {
                    ix = k
                    break
                }
            }

            if ix == usize::MAX {
                continue
            }

            var nm = self._spell->leaf(f)
            self._cg->out()->spell(
                self._at(d),
                "static_assert(__builtin_offsetof(" + x + ", " + nm + ") + " + x + "::" + zk + "(" + zi + f"<{ix}>" + "{}) == " + f"{ie->zst_offsets[i]});",
            )

            self._cg->out()->brk()
        }

        self._spell->quiet_offsets(self._at(d), false)
    }

    priv fn _ret_subst(self, f: *Declarations::FunctionDecl, ie: *InstanceEntry?) -> string {
        if ie != &null && ie->panic_result != &null { // its set at the instance.
            return self._spell->_type(ie->panic_result)
        }

        if f->panic_result != &null { // PanicLowering's result (Compiler/Spec/Panic.md#paniclowering).
            return self._spell->_type(f->panic_result, ie)
        }

        if f->is_noreturn || f->return_type == &null {
            return "void"
        }

        return self._spell->return_spelling(f, ie)
    }
}
