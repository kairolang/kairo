/// --- The Kairo Project ----------------------- Codegen/Emit/Convert.k --- ///
///
///   EmitIR, part: conversions. A value written where a type is wanted (an
///   argument, an initializer, a returned value) with the cast, view or adapter
///   that makes it that type exactly, and the `as` casts.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts
import AST::DeclFacts::{
    decl_is_imported,
    decl_pattern,
    never_raw_fn,
}
import AST::ExprFacts::{
    expr_instance_typed,
    field_choice,
    is_temporary,
    strip_parens,
    strip_unsafe,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LangMembers,
    LowerTargets,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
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
import AST::Node::Declarations::{
    FieldDecl,
    FunctionDecl,
    ModuleDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ParenExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    VariantInitExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::ParamMode::ParamMode
import Codegen::Emit::Calls
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Lanes
import Codegen::Emit::Literals
import Codegen::Emit::Locals
import Codegen::Emit::Names
import Codegen::Emit::Operators
import Codegen::Emit::Stmts
import Codegen::Spell::Spell::Speller
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend EmitIR {
    /// Emit `e` where a value of `want` is required: the exactness cast
    /// if the canonicals differ. Initializers, returns and arguments all go
    /// through here.
    prot fn _value(self, e: *Expr?, want: *Type?, subst: *InstanceEntry? = null) {
        // of its field's own type, which is the instance's and not `want`
        if field_choice(e) != &null {
            self.emit(unwrap!(e))
            return
        }

        if self._nullable_array_value(e, want, subst) {
            return
        }

        if self._arr_alias_read(e) {
            self._arr_ptr_wrap(unwrap!(e))
            return
        }

        if self._array_view(e, want, subst) || self._const_slice_view(e, want, subst) {
            return
        }

        if self._fn_ref_adapter(e, want, subst) {
            return
        }

        if self._fn_effect_value(e, want) {
            return
        }

        if self._fn_spec_value(e, want) {
            return
        }

        if self._fn_into_open_nullable(e, want) {
            return
        }

        // `*T? -> *B?` through T's `derives` bound: dependent, so _needs_cast
        // leaves it to the instance, where Null has no converting ctor either.
        if self._param_nullable_upcast(e, want) && self._nullable_convert(e, want, subst) {
            return
        }

        if self._c_alias_value(e, want, subst) {
            self._cast_to(unwrap!(want), unwrap!(e), "reinterpret_cast", subst)
            return
        }

        // an imported function pointer in the header's spelling: the read
        // itself becomes Kairo's, whatever it then converts to (`?`, `fn`)
        if e != &null && self._is_raw_fn(e->type_) && self._c_alias_read(e) {
            var conv = self._needs_cast(e, want, subst)
            var held = if conv => (self._raw_as_fn(e, want)) else => ""
            if conv {
                self._cg->out()->spell(
                    e->range,
                    "static_cast<" + self._spell._type(unwrap!(want), subst) + ">(" + held,
                )
            }

            self._cast_to(unwrap!(e->type_), unwrap!(e), "reinterpret_cast", subst)
            if conv {
                self._cg->out()->spell(
                    e->range,
                    if (held.size() > 0) => ("}))") else => ")",
                )
            }

            return
        }

        if self._needs_cast(e, want, subst) {
            if self._nullable_convert(e, want, subst) {
                return
            }

            self._cast_to(unwrap!(want), unwrap!(e), "static_cast", subst)
            return
        }

        // no type to compare with here, so no cast was decided, but the
        // instance may hand a `*D?` and Null has no converting ctor
        if expr_instance_typed(e) && self._nullable_convert(e, want, subst) {
            return
        }

        if e != self._nn_wrapped && self._nonnull_field_read(e, want) {
            self._nonnull_wrap(
                e,
                want,
                fn () {
                    self.emit(unwrap!(e))
                },
            )

            return
        }

        self.emit(unwrap!(e))
    }

    /// `e` stored into `place` (an assignment, a field of a literal): where
    /// C spells the place's pointer type another way than Kairo does
    /// (_header_type), the value is cast to C's spelling. Same object, same
    /// width: Sema accepted it.
    prot fn _field_value(self, e: *Expr?, want: *Type?, place: *Decl?) {
        var *x? = strip_parens(e)
        var hdr = self._header_type(place)
        if x == &null || hdr.size() == 0 || isa<NullLiteralExpr>(x) {
            self._value(e, want)
            return
        }

        self._alias_value(unwrap!(e), hdr, want, fn () { self._value(e, want) })
    }

    /// C's spelling of the pointer `place` holds, "" where a Kairo value
    /// needs no cast to it: an imported field's own; an imported
    /// function-pointer variable's, which records no spelling, so C++ is
    /// asked for its type; `int (*)[2]` for a pointer to an array that is a
    /// parameter of the FFI function being written.
    priv fn _header_type(self, place: *Decl?) -> string {
        var *pd? = dyn_cast_if_present<ParamDecl>(place)
        if pd != &null && self._spell.ffi_array_param(self._cur_fn, pd).size() > 0 {
            // the pointer alone: an `@inout` one is spelled `int (*&)[2]`,
            // a reference no value casts to
            return self._spell.ffi_array_ptr(self._cur_fn, pd->type_)
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(place)
        if vd != &null && decl_is_imported(vd) && self._is_raw_fn(vd->type_) {
            return "__remove_cvref(decltype(" + self._spell.qual_name(vd) + "))"
        }

        var *fd? = dyn_cast_if_present<FieldDecl>(place)
        if fd != &null && (self._is_pointer(fd->type_) || self._is_raw_fn(fd->type_)) {
            return fd->cxx_alias_spelling()
        }

        return ""
    }

    /// What `emit` writes, `e` as a `want`, cast to `hdr`, the header's
    /// spelling of that pointer type. A function pointer is first given
    /// Kairo's own type: a function's name, a closure and a `fn` value all
    /// convert to it, and reinterpret_cast takes none but a pointer. An
    /// imported function's name has a header's type already and goes as it
    /// is, so C keeps the address it would see from C.
    prot fn _alias_value(self, e: *Expr, const hdr: string, want: *Type?, emit: fn()) {
        var raw = self._is_raw_fn(want)
        if raw {
            var *d? = self._fn_ref_decl(e)
            if d != &null && decl_is_imported(d) && !self._named_otherwise(unwrap!(d), want) {
                self.emit(e)
                return
            }

            // an FFI function over C's `int (*)[2]` has no Kairo function
            // type to go through, and its name is a plain C function
            if d != &null && self._fn_array_sig(d) {
                self._cg->out()->spell(
                    e->range,
                    "reinterpret_cast<" + hdr + ">(",
                )

                if self._spell.c_carried(d) {
                    self._cg->out()->spell(
                        e->range,
                        self._spell.c_symbol(unwrap!(d)),
                    )
                } else {
                    self.emit(e)
                }

                self._cg->out()->spell(e->range, ")")
                return
            }
        }

        self._cg->out()->spell(
            e->range,
            "reinterpret_cast<" + hdr + ">(" + (if (raw) => ("static_cast<" + self._spell._type(
                                                    unwrap!(want),
                                                ) + ">(")
                                                else => ""),
        )

        emit()
        self._cg->out()->spell(e->range, if (raw) => ("))") else => ")")
    }

    /// The declaration the name or chain `e` ends in, the field, parameter
    /// or variable of a place (`b.p`, `self.f`, `p`, `ns::g`), or null.
    prot fn _field_of(self, e: *Expr?) -> *Decl? {
        var *x?  = strip_unsafe(e)
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        if ni != &null {
            return ni->resolved_decl
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch == &null || ch->steps.size() == 0 {
            return &null
        }

        return ch->steps.get(ch->steps.size() - 1)->resolved_decl
    }

    priv fn _is_pointer(self, t: *Type?) -> bool {
        return t != &null
            && t->canonical != &null
            && isa_and_present<PointerType>(canon_unqual(t->canonical))
    }

    /// `t` is a raw `unsafe fn`, an imported function pointer included.
    prot fn _is_raw_fn(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *f? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(t->canonical),
        )

        return f != &null && f->is_raw && !f->is_unprototyped
    }

    /// `e` has the header's spelling of a pointer to a C integer alias where
    /// `want` is the same Kairo pointer, which C++ spells with the target's
    /// natural integer: a call of an imported function returning one
    /// (FFILinkage::cxx_alias_return), a read of an imported field of that
    /// type, or the address of an imported alias field (`&cell.v`, `UINTN`).
    /// The value is cast to Kairo's spelling (_value).
    priv fn _c_alias_value(self, e: *Expr?, want: *Type?, subst: *InstanceEntry?) -> bool {
        if e == &null || want == &null || !self._is_pointer(want) || !self._is_pointer(e->type_) {
            return false
        }

        if want->is_dependent() || self._needs_cast(e, want, subst) {
            return false
        }

        return self._c_alias_read(e)
    }

    /// `e` reads a value in the header's spelling where Kairo's differs: a
    /// call of an imported function with such a result, an imported field of
    /// such a pointer type (a function pointer's included), the address of an
    /// imported alias field, an imported function-pointer variable, which
    /// records no spelling and so always counts as one, or a parameter of the
    /// FFI function being written, in C's spelling.
    priv fn _c_alias_read(self, e: *Expr?) -> bool {
        var *x?    = strip_unsafe(e)
        var *call? = dyn_cast_if_present<CallExpr>(x)
        if call != &null {
            var *f? = dyn_cast_if_present<FunctionDecl>(
                self._callee_decl(call->callee),
            )

            return f != &null
                && (f->cxx_alias_return || self._spell.ffi_array_ptr(f, f->return_type).size() > 0)
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null {
            if u->is_mode_marker
                || u->materialize
                || u->fix != UnaryOperatorExpr::Fix::Prefix
                || u->op_token.kind != TokenKind::OpAmp {
                return false
            }

            var *af? = dyn_cast_if_present<FieldDecl>(
                self._field_of(u->operand),
            )

            return af != &null
                && af->cxx_alias_spelling().size() > 0
                && !self._is_pointer(af->type_)
        }

        return self._header_type(self._field_of(x)).size() > 0
    }

    /// `e` is a C pointer to an array (`int (*)[2]`) read from an imported
    /// call or field, where Kairo spells the pointee as the array record:
    /// every use wants the record pointer, whatever the wanted type (a
    /// generic parameter, a cast operand), so the read itself is converted.
    prot fn _arr_alias_read(self, e: *Expr?) -> bool {
        var *t? = if (e != &null) => (unwrap!(e)->type_) else => &null
        if t == &null || t->canonical == &null {
            return false
        }

        var *pt? = dyn_cast_if_present<PointerType>(canon_unqual(t->canonical))
        return pt != &null
            && isa_and_present<FixedArrayType>(canon_unqual(pt->pointee))
            && self._c_alias_read(e)
    }

    /// `::__kairo_arr_ptr(e)`: the same address as a pointer to the array
    /// record, which has the array's layout (_arr_alias_read).
    prot fn _arr_ptr_wrap(self, e: *Expr) {
        self._cg->out()->spell(
            e->range,
            "::" + LowerTargets::array_record_ptr() + "(",
        )

        self.emit(e)
        self._cg->out()->spell(e->range, ")")
    }

    /// -fnonnull-safe-pointers: `e`, written where a safe `*T` is wanted,
    /// reads a `*T` field with `.` or `->`. LLVM marks no field non-null, so
    /// the read is the one place to say it: the load then carries `!nonnull`.
    /// Only where a value is wanted (_value): a field written to is a place.
    prot fn _nonnull_field_read(self, e: *Expr?, want: *Type?) -> bool {
        if e == &null || !self._ptr_facts(want) || !self._ptr_facts(e->type_) {
            return false
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(self._strip(e))
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        if st->access_kind != ChainExpr::AccessKind::Dot
            && st->access_kind != ChainExpr::AccessKind::Arrow {
            return false
        }

        return isa_and_present<FieldDecl>(st->resolved_decl)
    }

    /// The value of the `return` being written, under -fnonnull-safe-pointers,
    /// when the function returns a safe `*T` as a pointer: a place operator
    /// or a C++ reference return hands back `T&` (_return), and a panicking
    /// function a Panic result, so `rt` is then no pointer and nothing is said.
    prot fn _nonnull_return(self, e: *Expr?, rt: *Type?) -> bool {
        return e != &null && self._ptr_facts(rt)
    }

    /// -fnonnull-safe-pointers: a safe `*T` is told to the optimizer as
    /// non-null (LowerTargets::nonnull_ptr).
    prot fn _nn_on(self, t: *Type?) -> bool {
        return self._cg->opts.nonnull_ptrs && Speller::nonnull_pointer(t)
    }

    /// A safe `*T` with a sized pointee is told to the optimizer as aligned
    /// (optimized builds) and, under -fnonnull-safe-pointers, as
    /// dereferenceable (LowerTargets::sized_ptr).
    prot fn _ps_on(self, t: *Type?) -> bool {
        return (self._cg->opts.align_ptrs || self._cg->opts.nonnull_ptrs)
            && Speller::sized_pointer(t)
    }

    /// Whether anything is said of a value of the type `t`.
    prot fn _ptr_facts(self, t: *Type?) -> bool {
        return self._nn_on(t) || self._ps_on(t)
    }

    /// `::__kairo_nn(<what emit writes>)` at `e`'s range (LowerTargets::
    /// nonnull_ptr): the value itself, which the optimizer is told is not null;
    /// and `::__kairo_ps(...)` around it (LowerTargets::sized_ptr) where
    /// `t`, the type of the value, has a sized pointee.
    prot fn _nonnull_wrap(self, e: *Expr?, t: *Type?, emit: fn()) {
        var nn = self._nn_on(t)
        var ps = self._ps_on(t)
        if ps {
            self._cg->out()->spell(unwrap!(e)->range, "::" + LowerTargets::sized_ptr() + "(")
        }

        if nn {
            self._cg->out()->spell(unwrap!(e)->range, "::" + LowerTargets::nonnull_ptr() + "(")
        }

        emit()
        if nn {
            self._cg->out()->spell(unwrap!(e)->range, ")")
        }

        if ps {
            self._cg->out()->spell(unwrap!(e)->range, ")")
        }
    }

    /// `T? -> U?` with different inners that convert (`*D? -> *B?`,
    /// `*B? -> *const B?`, `i32? -> i64?`). Null has no
    /// converting constructor, so the static_cast every other exactness
    /// conversion gets is ill-formed C++ here. A parameter lambda (no
    /// capture-default, so it is valid in a global's initializer too)
    /// tests the source once, keeps its null, and converts only the value:
    ///
    ///   [](auto&& __kairo_h) noexcept -> N { if (__kairo_h.is_null()) { return N(); }
    ///       return N(static_cast<U>(__kairo_h.__value())); }(e)
    ///
    /// A source only the instance types (expr_instance_typed: a member or
    /// call through `self.dyn()` in a `: type` body) into a concrete `*U?`
    /// may turn out a nullable, a plain pointer or `null`, so the null test
    /// runs only on a source that has one and anything else constructs N
    /// as it is:
    ///
    ///   [](auto&& __kairo_h) noexcept -> N { if constexpr (requires {
    ///       __kairo_h.is_null(); __kairo_h.__value(); }) { <the body above> }
    ///       else { return N(static_cast<decltype(__kairo_h)&&>(__kairo_h)); } }(e)
    ///
    /// Only a pointer inner there: copying the value out is free for a
    /// pointer, not for an arbitrary payload. A nested `T??` is left alone:
    /// which level a null belongs to is not this conversion's to decide.
    /// True when it emitted.
    priv fn _nullable_convert(self, e: *Expr?, want: *Type?, subst: *InstanceEntry?) -> bool {
        if e == &null || want == &null || want->canonical == &null {
            return false
        }

        var inst = expr_instance_typed(e)
        if e->type_ == &null && !inst {
            return false
        }

        var held = ""
        var *wn? = canon_unqual(want->canonical)
        if wn == &null || (!isa<NullableType>(wn)) {
            return false
        }

        var *wt? = self._nullable_inner(wn)
        if wt == &null || isa<NullableType>(wt) {
            return false
        }

        if inst {
            if (!isa<PointerType>(wt)) || wn->is_dependent() || wn->is_instantiation_dependent() {
                return false
            }
        } else {
            var *hn? = canon_unqual(e->type_)
            if hn == &null || (!isa<NullableType>(hn)) {
                return false
            }

            var *ht? = self._nullable_inner(hn)
            if ht == &null || wt == ht || isa<NullableType>(ht) {
                return false
            }

            held = self._raw_as_fn(e, want)
        }

        var nt   = self._spell._type(want, subst)
        var it   = self._spell._type(cast<NullableType>(wn)->inner, subst)
        var hv   = LowerTargets::panic_wrap_src()
        var nx   = if (self._cg->opts.unwind) => ("") else => " noexcept"
        var nn   = hv.copy() + "." + LowerTargets::nullable_is_null() + "()"
        var nv   = hv.copy() + "." + LowerTargets::nullable_value() + "()"
        var shut = if (held.size() > 0) => ("}))); ") else => "));"
        var body = "if (" + nn + ") { return " + nt + "(); } return " + nt + "(static_cast<" + it + ">(" + held + nv + shut
        if inst {
            body = "if constexpr (requires { " + nn + "; " + nv + "; }) { " + body + " } else { return " + nt + "(static_cast<decltype(" + hv + ")&&>(" + hv + ")); }"
        }

        self._cg->out()->spell(
            e->range,
            "[](auto&& " + hv + ")" + nx + " -> " + nt + " { " + body + " }(",
        )

        self.emit(e)
        self._cg->out()->spell(e->range, ")")
        return true
    }

    /// `e` is a `*T?`, T a bare generic parameter, and `want` a nullable
    /// pointer to a record: the only such pair Sema accepts is the upcast a
    /// `derives` bound proves (Substitution::bound_derives_from).
    priv fn _param_nullable_upcast(self, e: *Expr?, want: *Type?) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        var *ht? = self._nullable_inner(canon_unqual(e->type_))
        var *wt? = self._nullable_inner(canon_unqual(want->canonical))
        if ht == &null || wt == &null || !isa<PointerType>(ht) || !self._record_pointee(wt) {
            return false
        }

        return isa_and_present<GenericParamType>(
            canon_unqual(cast<PointerType>(ht)->pointee),
        )
    }

    /// `a == b` / `a != b` on two different nullables where an operand is
    /// dependent (BinaryOperatorExpr::nullable_eq): there is no type to
    /// convert one to before the instance, so neither is converted. A
    /// parameter lambda tests both nulls (two nulls are equal, a null never
    /// equals a value) and compares the values only when both are present:
    ///
    ///   ([](auto&& __ka, auto&& __kb) noexcept -> bool {
    ///       if (__ka.is_null() || __kb.is_null()) { return __ka.is_null() == __kb.is_null(); }
    ///       return __ka.__value() == __kb.__value(); }(a, b))
    ///
    /// Parenthesized: as a subscript index, `v[[](...)]` opens a C++ attribute.
    prot fn _nullable_compare(self, n: *BinaryOperatorExpr) {
        var *s = self._cg->out()
        var a  = LowerTargets::op_lambda_lhs()
        var b  = LowerTargets::op_lambda_rhs()
        var nn = "." + LowerTargets::nullable_is_null() + "()"
        var nv = "." + LowerTargets::nullable_value() + "()"
        var nx = if (self._cg->opts.unwind) => ("") else => " noexcept"
        s->spell(
            n->range,
            "([](auto&& " + a + ", auto&& " + b + ")" + nx + " -> bool { if (" + a + nn + " || " + b + nn + ") { return " + a + nn + " ",
        )

        s->create(n->op_token)
        s->spell(n->range, " " + b + nn + "; } return " + a + nv + " ")
        s->create(n->op_token)
        s->spell(n->range, " " + b + nv + "; }(")
        self.emit(n->lhs)
        s->spell(n->range, ", ")
        self.emit(n->rhs)
        s->spell(n->range, "))")
    }

    /// True when clang would see a conversion Kairo already decided. Both
    /// sides concrete; identity is by canonical with top-level cv ignored. A
    /// parameter that IS one of `subst`'s generic parameters is read as the
    /// instance's argument for it; any other dependent parameter is left to
    /// the instantiation.
    prot fn _needs_cast(self, e: *Expr?, want: *Type?, subst: *InstanceEntry?) -> bool {
        if e == &null || want == &null {
            return false
        }

        var *have? = e->type_
        var *w?    = want->canonical
        if have == &null || w == &null {
            return false
        }

        if subst != &null
            && canon_unqual(w) != &null
            && unwrap!(canon_unqual(w))->kind == TypeKind::GenericParamType {
            var *s? = self._spell.subst_for(
                cast<GenericParamType>(unwrap!(canon_unqual(w))),
                subst,
            )

            if s != &null {
                w = s
            }
        }

        if have->is_dependent() || w->is_dependent() {
            return false
        }

        if have->is_instantiation_dependent() || w->is_instantiation_dependent() {
            return false
        }

        // A reference bound to its own referee (`const T& x = path`): no conversion.
        var *wu? = canon_unqual(w)
        if wu != &null && isa<CXXLValueRefType>(wu) {
            if canon_unqual(have) == canon_unqual(
                cast<CXXLValueRefType>(wu)->referee,
            ) {
                return false
            }
        }

        // `T&&` from a prvalue of T binds as it is. Only an lvalue Sema let
        // bind there (a MOVE value: CallTyping::arg_info) needs the cast.
        if wu != &null
            && isa<CXXRValueRefType>(wu)
            && e->value_category == Expr::ValueCategory::RValue {
            if canon_unqual(have) == canon_unqual(
                cast<CXXRValueRefType>(wu)->referee,
            ) {
                return false
            }
        }

        // A nullable moved out of its place (`x as T&&`) goes as it is, as a
        // record does: a parameter that refers to it refers to that object,
        // and a cast would build another that ends with the call.
        var *hc? = canon_unqual(have)
        if isa_and_present<NullableType>(wu)
            && isa_and_present<CXXRValueRefType>(hc)
            && canon_unqual(cast<CXXRValueRefType>(unwrap!(hc))->referee) == wu {
            return false
        }

        // A record by value is copy-constructed; `static_cast<Rec>(x)` is a
        // temporary and changes value category. Records go as they are.
        if unwrap!(canon_unqual(w))->kind == TypeKind::RecordType {
            return false
        }

        // A C++ type Kairo cannot read (`fmt::format_string<T...>`, opaque
        // until clang substitutes the callee's pack) reached from a C string
        // or a C++ object: Sema let it through only because clang said C++
        // converts it implicitly, so C++ performs the conversion and
        // the value goes as written. A cast would spell the
        // parameter's UNSUBSTITUTED type: `static_cast<fs<T ...>>` names a
        // T that does not exist at the call, and would also move fmt's
        // consteval format check off the literal it inspects.
        // So is a scalar handed to one: in a generic body a C++ member of an
        // instance over the body's parameters (`unordered_map<K, V>::reserve`)
        // takes a member type of the C++ template (`size_type`) that only
        // the template's own parameters spell (`unordered_map<_Key, ...>`).
        if unwrap!(canon_unqual(w))->kind == TypeKind::OpaqueFFIType {
            var *hu? = canon_unqual(have)
            if hu != &null
                && (hu->kind == TypeKind::RecordType
                    || hu->kind == TypeKind::PointerType
                    || hu->kind == TypeKind::OpaqueFFIType
                    || hu->kind == TypeKind::BuiltinType) {
                return false
            }
        }

        return canon_unqual(have) != canon_unqual(w)
    }

    /// A raw function (a name, a closure with no capture, an `unsafe fn`
    /// value) at a callee's `(fn ...)?` that names the callee's own
    /// parameters: there is no type here to cast to, and `Null` takes one
    /// conversion, so the `fn` value of the argument's own signature is made
    /// first. A bare `T?` is CallLowering's (_fn_value): `T` may be an `unsafe
    /// fn`. True when it emitted.
    priv fn _fn_into_open_nullable(self, e: *Expr?, want: *Type?) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        var *h? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(e->type_),
        )

        var *wc? = canon_unqual(want->canonical)
        if h == &null
            || !h->is_raw
            || wc == &null
            || !(wc->is_dependent() || wc->is_instantiation_dependent()) {
            return false
        }

        var *w? = dyn_cast_if_present<FunctionPointerType>(
            self._nullable_inner(wc),
        )

        if w == &null || w->is_raw {
            return false
        }

        self._cg->out()->spell(
            e->range,
            "::" + LowerTargets::fn_value() + "<" + self._spell.fn_signature(h) + ">(",
        )

        self._value(e, e->type_)
        self._cg->out()->spell(e->range, ")")
        return true
    }

    /// A `fn` value converted to a `fn` type with a wider panic effect (a set S into S' with S a subset, or no set into one; Compiler/Spec/Panic.md
    /// §2.10). The two C++ results differ, so the value is wrapped: a
    /// lambda holding it, whose result is `__kairo_pcall<R'>` of the call
    /// (the panic result forwarded, or the plain value as Ok). True when it
    /// emitted.
    ///
    ///   ::__kairo_fn<R'(A)>::own(new auto([__kairo_w = ::__kairo_fn<R(A)>(e)]
    ///       (A __kairo_a0) noexcept -> R' { return ::__kairo_pcall<R'>(__kairo_w, a0); }))
    ///
    /// A `(fn ...)?` target is looked through: the wrapper is the
    /// `T` whose non-explicit `Null(T&&)` makes the Null at every
    /// copy-initialization site. A `(fn ...)?` SOURCE as well keeps its
    /// null: a parameter lambda (one with no capture-default, so it is valid
    /// in a global's initializer too) tests it once and wraps only the
    /// value, `__kairo_h.__value()`.
    priv fn _fn_effect_value(self, e: *Expr?, want: *Type?) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        var *wt? = self._nullable_inner(canon_unqual(want->canonical))
        var *ht? = self._nullable_inner(canon_unqual(e->type_))
        var *w? = dyn_cast_if_present<FunctionPointerType>(
            if (wt != &null) => (wt) else => canon_unqual(want->canonical),
        )

        var *h? = dyn_cast_if_present<FunctionPointerType>(
            if (ht != &null) => (ht) else => canon_unqual(e->type_),
        )

        if w == &null || h == &null || w == h || w->panic_result == &null {
            return false
        }

        // A nullable source needs a nullable target to keep its null in;
        // anything else is not this conversion.
        if ht != &null && wt == &null {
            return false
        }

        // A raw target holds no lambda to wrap the value in (a raw
        // panicking `fn` is left to plain conversion).
        if w->is_raw {
            return false
        }

        if h->panic_result == w->panic_result {
            return false
        }

        var nx = if (self._cg->opts.unwind) => ("") else => " noexcept"
        if ht != &null {
            var nt = self._spell._type(want)
            var hv = LowerTargets::panic_wrap_src()
            self._cg->out()->spell(
                e->range,
                "[](auto&& " + hv + ")" + nx + " -> " + nt + " { if (" + hv + "." + LowerTargets::nullable_is_null() + "()) { return " + nt + "(); } return ",
            )

            self._fn_effect_wrap(
                e,
                w,
                h,
                hv + "." + LowerTargets::nullable_value() + "()",
            )

            self._cg->out()->spell(e->range, "; }(")
            self.emit(e)
            self._cg->out()->spell(e->range, ")")
            return true
        }

        self._fn_effect_wrap(e, w, h, "")
        return true
    }

    /// A function NAMED as a `fn` value whose C++ declaration takes a
    /// by-value parameter as `const T&` (Speller::by_ref_value_param: a
    /// written `const s: string`, or one ParamPassInference inferred).
    /// Its `fn` type says `string`, and `R(const string&)` converts to no
    /// `__kairo_fn<R(string)>`, so the value is a captureless adapter with the
    /// type's own parameters, calling the function:
    ///
    ///   static_cast<W>(::__kairo_fn<R(A)>(+[](A __kairo_a0) noexcept -> R {
    ///       return ::ns::f(static_cast<decltype(__kairo_a0)&&>(__kairo_a0)); }))
    ///
    /// (a raw target takes the lambda's own pointer; an effect-widening
    /// target wraps the adapter as _fn_effect_value wraps a name). The
    /// adapter is at the use, so the function's signature stays a fact of
    /// its own body whoever takes its address, in whatever run (the
    /// cross-TU rule). The one cost is the argument's copy into the adapter,
    /// which a by-value call through a `fn` value always made. True when it
    /// emitted.
    ///
    /// Where C calls the raw target by a signature of its own (Speller::
    /// c_fn), every function goes by _c_entry instead.
    priv fn _fn_ref_adapter(self, e: *Expr?, want: *Type?, subst: *InstanceEntry? = null) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        // A generic function named with its arguments (`f<C>`) is one
        // too: `targs` spells them after its name.
        var *d?   = self._fn_ref_decl(e)
        var targs = ""
        if d == &null {
            d = self._fn_ref_generic(e)
            if d == &null {
                return false
            }

            targs = self._spell.args_of(
                self._written_targs(unwrap!(strip_unsafe(e))),
                d,
            )
        }

        var *h? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(e->type_),
        )

        var *wt? = self._nullable_inner(canon_unqual(want->canonical))
        var *w? = dyn_cast_if_present<FunctionPointerType>(
            if (wt != &null) => (wt) else => canon_unqual(want->canonical),
        )

        // The target is the parameter's type as the callee writes it when
        // that names the callee's own type parameters: the value's own
        // type is then the one this scope can spell.
        var *wc? = canon_unqual(want->canonical)
        var dep = wc != &null && (wc->is_dependent() || wc->is_instantiation_dependent())
        // A bare `T` (`fs.push(f)`) is no function type: the instance casts
        // the argument to its own, which a C or C++ function in another
        // spelling has no conversion to.
        var alias = self._fn_alias_sig(d)
        var other = self._named_otherwise(unwrap!(d), e->type_)
        var bare = w == &null
            && dep
            && (alias
                || other
                || self._ffi_array_sig(d)
                || self._names_c_entry(e)
                    && subst != &null
                    && self._spell._type(want, subst) == self._spell._type(
                        e->type_,
                    ))

        if bare {
            w = h
        }

        if h == &null || w == &null {
            return false
        }

        if h->params.size() != d->params.size() || h->modes.size() < h->params.size() {
            return false
        }

        var *cw = if dep => (unwrap!(h)) else => unwrap!(w)
        if w->is_raw && self._spell.c_fn(cw).size() > 0 {
            self._c_entry(
                e,
                unwrap!(if dep => (e->type_) else => want),
                unwrap!(h),
                cw,
                unwrap!(d),
                targs,
            )

            return true
        }

        // Or one whose `fn` type passes a by-value parameter as `T&&`
        // (Speller::value_param_form: a destructive class) while the
        // function declares its own by value: a function that keeps its
        // by-value parameters, or a generic one whose parameter names an
        // own type parameter C++ may deduce (DeclFacts::value_param_rule).
        var any = false
        for var i: usize = 0; i < d->params.size(); ++i {
            if Speller::by_ref_value_param(d->params[i])
                || !w->is_raw && self._spell.ffi_array_param(d, d->params[i]).size() > 0 {
                any = true
            }

            // A generic function's parameter of a type an instance
            // decides differs only at a destructive instance, which
            // `::__kairo_fn_of` tells apart.
            var form = Speller::value_param_form(*h->params.get(i))
            if DeclFacts::param_is_plain_value(d->params[i])
                && (form == 1 || form == 2 && targs.size() > 0)
                && !Speller::value_param_passed_rref(d, d->params[i]) {
                any = true
            }
        }

        var ffi_ret = !w->is_raw && self._spell.ffi_array_ptr(d, d->return_type).size() > 0
        if other && !alias && targs.size() == 0 {
            var *at? = want
            if dep {
                at = &null
            }

            self._named_as(unwrap!(e), unwrap!(d), unwrap!(h), any, at)
            return true
        }

        // A C or C++ function over an integer type Kairo spells otherwise
        // (`DWORD`). Where C++ deduces the parameter it takes any pointer,
        // and the function goes as it is; an `@unwind(never)` one it is not
        // is an entry there too.
        if !any && !ffi_ret && !bare && !other && (dep || !alias) {
            return false
        }

        if dep {
            w    = h
            want = e->type_
        }

        // The adapter unwinds as the function it calls does; one that is an
        // `@unwind(never)` pointer or in a `fn` value ends an exception.
        var nx = if (h->is_noexcept
                     || self._no_throw(d)
                     || !w->is_raw && !self._cg->opts.unwind) => (" noexcept")
                 else => ""
        var *ret_t? = if (h->panic_result != &null) => (h->panic_result) else => h->return_type
        var ps      = ""
        var fa      = ""
        for var i: usize = 0; i < h->params.size(); ++i {
            var an = LowerTargets::panic_wrap_arg(i)
            if i > 0 {
                ps += ", "
                fa += ", "
            }

            ps += self._spell.param_named(h->params[i], h->modes[i], an)
            // an FFI pointer to an array is C's `int (*)[2]`, the fn type's
            // is the record pointer: same address
            var ca = self._spell.ffi_array_param(d, d->params[i])
            var pa = self._alias_kind(d->params[i])
            if ca.size() > 0 {
                fa += "reinterpret_cast<" + ca + ">(" + an + ")"
            } else if pa.size() > 0 {
                fa += pa + "<" + Speller::cxx_param_spelling(d, d->params[i]) + ">(" + an + ")"
            } else {
                fa += "static_cast<decltype(" + an + ")&&>(" + an + ")"
            }
        }

        var call = self._spell.qual_name(d) + targs + "(" + fa + ")"
        if ffi_ret {
            call = "::" + LowerTargets::array_record_ptr() + "(" + call + ")"
        } else if d->cxx_alias_return && !self._type_is_builtin_int(d->return_type) {
            call = "reinterpret_cast<" + self._spell.decl(ret_t, "") + ">(" + call + ")"
        }

        var adapt = "+[](" + ps + ")" + nx + " -> " + self._spell.decl(
            ret_t,
            "",
        ) + " { return " + call + "; }"
        if targs.size() > 0 {
            adapt = "::" + LowerTargets::fn_value_of() + "<&" + self._spell.qual_name(
                d,
            ) + targs + ", " + self._spell.fn_signature(h) + nx + ">::get()"
        }

        // The widening conversion _fn_effect_value makes of a name, of the adapter.
        var widen = w != h
            && w->panic_result != &null
            && !w->is_raw
            && h->panic_result != w->panic_result
        if widen {
            self._fn_effect_wrap(e, w, h, adapt)
            return true
        }

        var wspell = self._spell._type(want)
        if w->is_raw {
            self._cg->out()->spell(
                e->range,
                "static_cast<" + wspell + ">(" + adapt + ")",
            )

            return true
        }

        self._cg->out()->spell(
            e->range,
            "static_cast<" + wspell + ">(::" + LowerTargets::fn_value() + "<" + self._spell.fn_signature(
                h,
            ) + ">(" + adapt + "))",
        )

        return true
    }

    /// `d`, named where the raw pointer `t` is wanted, has another C++ type
    /// than `t`: `t` is `noexcept` and `d`'s declaration is not (a C function,
    /// -funwind), or a parameter of `t` is a `noexcept` function pointer and
    /// `d`'s is a plain one. C++ converts neither; Sema allowed both
    /// (Conversion::name_rank).
    priv fn _named_otherwise(self, d: *FunctionDecl, t: *Type?) -> bool {
        var *tc? = if (t != &null && t->canonical != &null) => (t->canonical) else => t
        var *nt? = self._nullable_inner(canon_unqual(tc))
        var *h?  = never_raw_fn(if (nt != &null) => (nt) else => tc)
        if h == &null || h->params.size() != d->params.size() {
            return false
        }

        var unsafe *head = d->first_decl()
        var        *hd?  = unsafe (head as *FunctionDecl?)
        if h->is_noexcept
            && !d->no_unwind
            && !d->ffi_noexcept
            && !(decl_is_imported(hd) && unwrap!(hd)->ffi_noexcept) {
            return true
        }

        for var i: usize = 0; i < d->params.size(); ++i {
            var *dt? = d->params[i]->type_
            var *dp? = dyn_cast_if_present<FunctionPointerType>(
                if (dt != &null) => (canon_unqual(dt->canonical)) else => &null,
            )

            var *hp? = dyn_cast_if_present<FunctionPointerType>(
                canon_unqual(h->params[i]),
            )

            if dp != &null && hp != &null && hp->is_noexcept && !dp->is_noexcept {
                return true
            }
        }

        return false
    }

    /// Writes `d`, named by `e`, as a pointer of the type `h`, which its C++
    /// type is not (_named_otherwise), then converts it to `want` when that is
    /// given and another type. The pointer is `d`'s own address. The
    /// conditional on __builtin_constant_p is how clang takes a
    /// reinterpret_cast in a constant expression, so an `eval` or a `static`
    /// holds one.
    ///
    /// Where `d` may be thrown through and `h` may not (-funwind), or passes a
    /// parameter in another way (`by_ref`), it is
    /// `::__kairo_fn_of<d, h>::get()`, a function that calls `d`: one address
    /// in the whole program, and it terminates if an exception reaches it.
    priv fn _named_as(self,
                      e:      *Expr,
                      d:      *FunctionDecl,
                      h:      *FunctionPointerType,
                      by_ref: bool,
                      want:   *Type?) {
        var nx = if (h->is_noexcept) => (" noexcept") else => ""
        var f  = self._declared_ptr(d, h, "")
        var s  = ""
        if by_ref || h->is_noexcept && self._cg->opts.unwind && !self._no_throw(d) {
            s = "::" + LowerTargets::fn_value_of() + "<" + f + ", " + self._spell.fn_signature(
                h,
            ) + nx + ">::get()"
        } else {
            s = EmitIR::_const_ptr(self._spell.raw_fn_type(h, nx), f)
        }

        var *wt? = want
        if wt != &null && canon_unqual(wt->canonical) != h {
            s = "static_cast<" + self._spell._type(unwrap!(wt)) + ">(" + s + ")"
        }

        self._cg->out()->spell(e->range, s)
    }

    /// `f`, the address of a function, as a `to`, in a constant expression too
    /// (_named_as).
    priv static fn _const_ptr(const to: string, const f: string) -> string {
        var c = "reinterpret_cast<" + to + ">(" + f + ")"
        return "(__builtin_constant_p(" + c + ") ? " + c + " : " + c + ")"
    }

    /// `d`'s address, in the pointer type of its own declaration, `nx` after
    /// the signature: the type picks an overload. A C function has none.
    priv fn _declared_ptr(self,
                          d:        *FunctionDecl,
                          h:        *FunctionPointerType,
                          const nx: string) -> string {
        var f = "&" + self._spell.qual_name(d)
        if d->is_ffi_c() {
            return f
        }

        var ps = ""
        for var i: usize = 0; i < d->params.size(); ++i {
            ps += (if (i > 0) => (", ") else => "") + self._spell.param_decl(
                d->params[i],
                "",
                &null,
                &null,
                d,
            )
        }

        var *r? = if (h->panic_result != &null) => (h->panic_result) else => h->return_type
        return "static_cast<::" + LowerTargets::raw_fn() + "<" + Speller::call_conv_attr(
            h->call_conv,
        ) + self._spell.decl(r, "(" + ps + ")") + nx + ">>(" + f + ")"
    }

    /// `d` named where the raw `want`, a pointer `w` or a nullable one, is
    /// called by C's signature: the C symbol itself of an `ffi "c"` function,
    /// so C gets the address it would see from C, and for any other the one C
    /// function of LowerTargets::c_fn that calls it. Two pointers to one
    /// function are equal either way.
    priv fn _c_entry(self,
                     e:           *Expr,
                     want:        *Type,
                     h:           *FunctionPointerType,
                     w:           *FunctionPointerType,
                     d:           *FunctionDecl,
                     const targs: string) {
        var at = ""
        if targs.size() == 0
            && self._spell.c_carried(d)
            && !(w->is_noexcept && self._cg->opts.unwind && !self._no_throw(d)) {
            at = "&" + self._spell.c_symbol(d)
            if self._fn_alias_sig(d) || self._named_otherwise(d, w) {
                at = EmitIR::_const_ptr(
                    self._spell.raw_fn_type(
                        w,
                        if (w->is_noexcept) => (" noexcept") else => "",
                    ),
                    at,
                )
            }
        } else {
            var of = if (targs.size() > 0) => ("&" + self._spell.qual_name(d) + targs)
                     else => self._declared_ptr(
                         d,
                         h,
                         if (d->no_unwind) => (" noexcept") else => "",
                     )

            at = self._spell.c_fn(w) + "::template " + LowerTargets::c_fn_at() + "<" + of + ">()"
        }

        self._cg->out()->spell(
            e->range,
            "static_cast<" + self._spell._type(want) + ">(" + at + ")",
        )
    }

    /// `e` names a function, in a raw type C calls by its own signature.
    priv fn _names_c_entry(self, e: *Expr) -> bool {
        var *f? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(e->type_),
        )

        return f != &null && self._spell.c_fn(f).size() > 0 && self._names_function(e)
    }

    priv fn _names_function(self, e: *Expr) -> bool {
        return self._fn_ref_decl(e) != &null || self._fn_ref_generic(e) != &null
    }

    /// What opens the `fn` value `want` needs of the raw pointer `e` (or of
    /// a nullable one's value) before the pointer, and `})` closes it: the
    /// value holds the pointer and calls it by Kairo's signature
    /// (LowerTargets::c_fn). "" where the pointer converts by itself; a
    /// function's name has Kairo's own type.
    priv fn _raw_as_fn(self, e: *Expr, want: *Type?) -> string {
        if !self._cg->opts.msvc || want == &null || e->type_ == &null || self._names_function(e) {
            return ""
        }

        var *wc? = canon_unqual(
            if (want->canonical != &null) => (want->canonical) else => want,
        )

        var *wt? = self._nullable_inner(wc)
        var *hc? = canon_unqual(e->type_)
        var *ht? = self._nullable_inner(hc)
        var *w? = dyn_cast_if_present<FunctionPointerType>(
            if (wt != &null) => (wt) else => wc,
        )

        var *h? = dyn_cast_if_present<FunctionPointerType>(
            if (ht != &null) => (ht) else => hc,
        )

        if w == &null || w->is_raw || h == &null {
            return ""
        }

        var c = self._spell.c_fn(h)
        if c.size() == 0 {
            return ""
        }

        return "::" + LowerTargets::fn_value() + "<" + self._spell.fn_signature(
            h,
        ) + ">::" + LowerTargets::fn_value_small() + "(" + c + "{"
    }

    /// `n`, an `==` or `!=` of two raw pointers one of which names a function
    /// C calls by a signature of its own: compared by the entry a store of it
    /// writes (_c_entry), and a header's pointer in Kairo's type. True when it
    /// emitted.
    prot fn _entry_compare(self, n: *BinaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if !self._cg->opts.msvc
            || k != TokenKind::OpEqualEqual && k != TokenKind::OpExclaimEqual
            || !self._is_raw_fn(n->lhs->type_)
            || !self._is_raw_fn(n->rhs->type_)
            || !self._names_c_entry(n->lhs) && !self._names_c_entry(n->rhs) {
            return false
        }

        self._cg->out()->spell(n->range, "(")
        self._value(n->lhs, n->lhs->type_)
        self._cg->out()->create(n->op_token)
        self._value(n->rhs, n->rhs->type_)
        self._cg->out()->spell(n->range, ")")
        return true
    }

    /// No exception leaves `d`: it is `noexcept`, or a C function of a header
    /// or the definition of one.
    priv fn _no_throw(self, d: *FunctionDecl) -> bool {
        if d->no_unwind || d->ffi_noexcept {
            return true
        }

        var unsafe *head = d->first_decl()
        var        *h?   = unsafe (head as *FunctionDecl?)
        return decl_is_imported(h)
            && (unwrap!(h)->ffi_noexcept || unwrap!(h)->ffi_c_unspecified)
    }

    /// A parameter or the result of the FFI function `d` is C's `int (*)[2]`.
    priv fn _fn_array_sig(self, d: *FunctionDecl) -> bool {
        if self._spell.ffi_array_ptr(d, d->return_type).size() > 0 {
            return true
        }

        for var i: usize = 0; i < d->params.size(); ++i {
            if self._spell.ffi_array_param(d, d->params[i]).size() > 0 {
                return true
            }
        }

        return false
    }

    /// A parameter or the result of `d` is a C type Kairo spells with another
    /// of its width, so `d`'s address has no Kairo function type.
    priv fn _fn_alias_sig(self, d: *FunctionDecl) -> bool {
        if d->cxx_alias_return {
            return true
        }

        for var i: usize = 0; i < d->params.size(); ++i {
            if self._alias_kind(d->params[i]).size() > 0 {
                return true
            }
        }

        return false
    }

    /// A parameter or the result of `d`, a C function with a body here, is a
    /// pointer to an array, which `d` declares in C's spelling.
    priv fn _ffi_array_sig(self, d: *FunctionDecl) -> bool {
        for var i: usize = 0; i < d->params.size(); ++i {
            if self._spell.ffi_array_param(d, d->params[i]).size() > 0 {
                return true
            }
        }

        return self._spell.ffi_array_ptr(d, d->return_type).size() > 0
    }

    /// The cast that takes a Kairo value to `p`'s C spelling, "" when the
    /// two are one type.
    priv fn _alias_kind(self, p: *ParamDecl) -> string {
        if p->cxx_alias_ptr {
            return "reinterpret_cast"
        }

        return if (p->cxx_int_alias || p->cxx_float_alias) => ("static_cast") else => ""
    }

    /// A speculatable function (FunctionDecl::speculatable) NAMED as a `fn`
    /// value: the value says so, for `__builtin_fn_speculatable` to read
    /// back wherever the value is copied to:
    ///
    ///   ::__kairo_fn<R(A)>(::ns::f, ::__kairo_spec{})
    ///
    /// Only a predicate (a `bool` result): that is what a scan evaluates
    /// ahead of the element that ends it. And only where a `fn` value of
    /// the function's own shape is wanted (a nullable one is looked
    /// through, and a parameter type that depends on its callee's generic
    /// parameters is that type once instantiated, or the plain name would
    /// not convert either). Every other route to a `fn` value keeps its
    /// spelling and makes a value that says no, which is always a correct
    /// answer. True when it emitted.
    priv fn _fn_spec_value(self, e: *Expr?, want: *Type?) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        var *d? = self._fn_ref_decl(e)
        if d == &null {
            return false
        }

        var unsafe *c = d->canonical_decl()
        if self._cg->opts.strict_fp
            || !self._spell.may_mark(d)
            || !(d->speculatable || c != &null && c->speculatable) {
            return false
        }

        if unwrap!(e->type_)->is_dependent() || unwrap!(e->type_)->is_instantiation_dependent() {
            return false
        }

        // The name's own type is the raw function's; the value wanted holds it.
        var *h? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(e->type_),
        )

        if h == &null || h->panic_result != &null || h->call_conv != 0 || h->is_unprototyped {
            return false
        }

        var *rb? = self._builtin_of(h->return_type)
        if rb == &null || rb->builtin != BuiltinKind::Bool {
            return false
        }

        var *wc? = canon_unqual(want->canonical)
        var *wt? = self._nullable_inner(wc)
        if wt != &null {
            wc = wt
        }

        var *w? = dyn_cast_if_present<FunctionPointerType>(wc)
        if w == &null || w->is_raw {
            return false
        }

        var open = unwrap!(wc)->is_dependent() || unwrap!(wc)->is_instantiation_dependent()
        if !open && !self._fn_same_shape(h, w) {
            return false
        }

        self._cg->out()->spell(
            e->range,
            "::" + LowerTargets::fn_value() + "<" + self._spell.fn_signature(
                if (open) => (h) else => w,
            ) + ">(",
        )

        self.emit(e)
        self._cg->out()->spell(
            e->range,
            ", ::" + LowerTargets::fn_value_spec() + "{})",
        )

        return true
    }

    /// `h` and `w` take the same parameters the same way and return the
    /// same type, with no panic set: they differ at most in being raw.
    priv fn _fn_same_shape(self, h: *FunctionPointerType, w: *FunctionPointerType) -> bool {
        if h->params.size() != w->params.size()
            || h->modes.size() != w->modes.size()
            || w->panic_result != &null
            || w->call_conv != h->call_conv
            || h->canon_panics != w->canon_panics {
            return false
        }

        for var i: usize = 0; i < h->params.size(); ++i {
            if is_null_addr(h->params[i]) || is_null_addr(w->params[i]) {
                return false
            }

            if h->params[i]->canonical != w->params[i]->canonical {
                return false
            }
        }

        for var i: usize = 0; i < h->modes.size(); ++i {
            if h->modes[i] != w->modes[i] {
                return false
            }
        }

        if h->return_type == &null || w->return_type == &null {
            return h->return_type == w->return_type
        }

        return unwrap!(h->return_type)->canonical == unwrap!(w->return_type)->canonical
    }

    /// The generic free function or static member `e` names as a value
    /// with its type arguments written (`f<C>`, `ns::f<C>`), or null. Its
    /// arguments are the last name's; a qualifier that takes arguments, or
    /// goes through a value or a witness, is not one.
    priv fn _fn_ref_generic(self, e: *Expr) -> *FunctionDecl? {
        var *x? = strip_unsafe(e)
        if x == &null {
            return &null
        }

        var d: *Decl? = null
        if isa<NamedIdentExpr>(x) {
            var *ni = cast<NamedIdentExpr>(x)
            if ni->generic_args.size() == 0 {
                return &null
            }

            d = ni->resolved_decl
            if d != &null && self._is_local(d) {
                return &null
            }
        } else if isa<ChainExpr>(x) {
            var *ce = cast<ChainExpr>(x)
            if ce->steps.size() == 0 {
                return &null
            }

            if ce->base != &null {
                var *hb? = dyn_cast_if_present<NamedIdentExpr>(ce->base)
                if hb == &null || hb->resolved_decl == &null || hb->generic_args.size() > 0 {
                    return &null
                }

                if !isa_and_present<ModuleDecl>(hb->resolved_decl) {
                    return &null
                }
            }

            for var i: usize = 0; i < ce->steps.size(); ++i {
                var *st = ce->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::ColonColon
                    || st->through != &null
                    || st->witness_iface != &null {
                    return &null
                }

                if (st->generic_args.size() > 0) != (i + 1 == ce->steps.size()) {
                    return &null
                }
            }

            d = ce->steps.get(ce->steps.size() - 1)->resolved_decl
        } else {
            return &null
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null || f->generic_params.size() == 0 || f->is_method() {
            return &null
        }

        return f
    }

    /// The non-generic free function or static member `e` names as a
    /// value (`f`, `ns::f`, `T::make`), or null.
    priv fn _fn_ref_decl(self, e: *Expr) -> *FunctionDecl? {
        var *x? = strip_unsafe(e)
        if x == &null {
            return &null
        }

        var d: *Decl? = null
        if isa<NamedIdentExpr>(x) {
            var *ni = cast<NamedIdentExpr>(x)
            if ni->generic_args.size() > 0 {
                return &null
            }

            d = ni->resolved_decl
            if d != &null && self._is_local(d) {
                return &null
            }
        } else if isa<ChainExpr>(x) {
            var *ce = cast<ChainExpr>(x)
            if ce->steps.size() == 0 {
                return &null
            }

            // `ns::f` / `T::make`: the head names a module or a type, never a value.
            if ce->base != &null {
                var *hb? = dyn_cast_if_present<NamedIdentExpr>(ce->base)
                if hb == &null || hb->resolved_decl == &null {
                    return &null
                }

                if !(isa_and_present<ModuleDecl>(hb->resolved_decl)
                    || self._is_type_decl(hb->resolved_decl)) {
                    return &null
                }
            }

            for var i: usize = 0; i < ce->steps.size(); ++i {
                var *st = ce->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::ColonColon {
                    return &null
                }

                if st->generic_args.size() > 0
                    || st->through != &null
                    || st->witness_iface != &null {
                    return &null
                }
            }

            d = ce->steps.get(ce->steps.size() - 1)->resolved_decl
        } else {
            return &null
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null || f->generic_params.size() > 0 {
            return &null
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && f->params[i]->is_self {
                return &null
            }
        }

        return f
    }

    /// `t`'s inner canonical when `t` is a `T?`, else null.
    priv fn _nullable_inner(self, t: *Type?) -> *Type? {
        if t == &null || !isa<NullableType>(t) {
            return &null
        }

        var *inn = cast<NullableType>(t)->inner
        if is_null_addr(inn) {
            return &null
        }

        if inn->canonical != &null {
            inn = unwrap!(inn->canonical)
        }

        return canon_unqual(inn)
    }

    /// _fn_effect_value's owned wrapper lambda of `h` as `w`, holding
    /// `e`, or, when `src` is not empty, that C++ text in its place.
    priv fn _fn_effect_wrap(self,
                            e:         *Expr?,
                            w:         *FunctionPointerType,
                            h:         *FunctionPointerType,
                            const src: string) {
        var rw = self._spell._type(w->panic_result)
        var ps = ""
        var fa = ""
        for var i: usize = 0; i < w->params.size(); ++i {
            var m = if (i < w->modes.size()) => (w->modes[i]) else => ParamMode::Value
            var an = LowerTargets::panic_wrap_arg(i)
            if i > 0 {
                ps += ", "
            }

            ps += self._spell.param_named(w->params[i], m, an)
            fa += ", static_cast<decltype(" + an + ")&&>(" + an + ")"
        }

        var nx   = if (self._cg->opts.unwind) => ("") else => " noexcept"
        var fv   = "::" + LowerTargets::fn_value()
        var wn   = LowerTargets::panic_wrapped()
        var held = self._raw_as_fn(unwrap!(e), w)
        self._cg->out()->spell(
            unwrap!(e)->range,
            fv.copy() + "<" + self._spell.fn_signature(
                w,
            ) + ">::" + LowerTargets::fn_value_own() + "(new auto([" + wn + " = " + fv + "<" + self._spell.fn_signature(
                h,
            ) + ">(" + held,
        )

        if src.size() > 0 {
            self._cg->out()->spell(unwrap!(e)->range, src)
        } else {
            self.emit(unwrap!(e))
        }

        self._cg->out()->spell(
            unwrap!(e)->range,
            (if (held.size() > 0) => ("})") else => "") + ")](" + ps + ") mutable" + nx + " -> " + rw + " { return ::" + LowerTargets::panic_call_as() + "<" + rw + ">(" + wn + fa + "); }))",
        )
    }

    /// `[T; N]` where a record is wanted: Sema's array -> slice view
    /// (Conversion::array_views_as), the only way an array meets a record.
    /// Spelled as the record's `(data, len)` construction over the array's
    /// own storage; `&(a)[0]` is the first element whichever way the array
    /// was declared. An array whose element or extent is a parameter of the
    /// enclosing generic (`[u8; N]` in `class <eval N: usize>`, `[T; N]`)
    /// is spelled the same way, its extent the parameter itself: C++ has no
    /// conversion from a C array to the record. A slice parameter of a
    /// generic callee (`[const T;]` of an `extend <T> Slice<T>` member) is
    /// spelled through the call's instance `subst` (_slice_in): C++ deduces
    /// no template argument through the conversion. True when it emitted.
    prot fn _array_view(self, e: *Expr?, want: *Type?, subst: *InstanceEntry?) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        var *have? = canon_unqual(e->type_)
        var *w?    = canon_unqual(want->canonical)
        if have == &null || w == &null {
            return false
        }

        if have->kind != TypeKind::FixedArrayType || w->kind != TypeKind::RecordType {
            return false
        }

        // A dependent target without an instance is the enclosing generic's
        // own type, spelled as it is; with one it is the callee's, which only
        // a Slice target spells through `subst`.
        if w->is_dependent() && subst != &null && !self._slice_in(w, subst) {
            return false
        }

        var *fa = cast<FixedArrayType>(have)
        // a runtime array carries its length: `View(a.data, a.len)`, the
        // array evaluated once
        if fa->runtime_extent {
            self._cg->out()->spell(
                e->range,
                "::" + LowerTargets::rta_as_view() + "<" + self._view_type(
                    unwrap!(want),
                    subst,
                    fa->element,
                ) + ">(",
            )

            self.emit(e)
            self._cg->out()->spell(e->range, ")")
            return true
        }

        var ext = self._spell.array_extent(fa)
        // a temporary array (a list literal operand, `a == [1, 2]`) has no
        // address to take: `&(tmp)[0]` is ill-formed, the decay is not and
        // points into storage alive to the end of the full-expression, as
        // ListLiteralLowering's FullExpr slice relies on. Sema's SC082E
        // (reject_temp_array_view) keeps such a view out of every position
        // that outlives the full-expression.
        var temp = is_temporary(e)
        var open: string = if (temp) => ("(+(")
                           else => "(" + Speller::address_open(fa->element) + "("
        var close: string = if (temp) => (")") else => ")[0]" + Speller::address_close(fa->element)
        // an element that is itself an array is viewed as its record
        // (Speller::array_view_over)
        if isa_and_present<FixedArrayType>(canon_unqual(fa->element->canonical)) {
            open  = "(::" + LowerTargets::array_record_ptr() + open
            close = close + ")"
        }

        close = close + ", "
        self._cg->out()->spell(e->range, self._view_type(unwrap!(want), subst, fa->element) + open)
        self.emit(e)
        self._cg->out()->spell(e->range, close + ext + ")")
        return true
    }

    /// `w` is a Slice instance over a callee's parameters, spelled through
    /// the call's instance `subst`.
    priv fn _slice_in(self, w: *Type, subst: *InstanceEntry?) -> bool {
        var *rt? = dyn_cast<RecordType>(w)
        var *gs  = unwrap!(self._cg->tu)->global_scope
        if subst == &null || rt == &null || is_null_addr(gs) {
            return false
        }

        var *sd? = gs->well_known()->get(WellKnownType::Slice)
        return sd != &null && Speller::rep(decl_pattern(rt->decl)) == Speller::rep(sd)
    }

    /// The slice `want` a view over `elem` (the source's element) is built
    /// as: `want` through the call's instance `subst`. Dependent with no
    /// instance, `want` may name a callee's parameters (`[const T;]` of the
    /// `op ==` an `extend <T impl Eq> Slice<T>` declares, bound in a body
    /// of `fn <E>`), which are not in scope at the call: the view is of the
    /// source's own elements, so it is spelled over `elem`, const when
    /// `want`'s element is. The enclosing generic's own `[const T;]` comes
    /// out the same.
    priv fn _view_type(self, want: *Type, subst: *InstanceEntry?, elem: *Type?) -> string {
        var *w? = dyn_cast_if_present<RecordType>(canon_unqual(want->canonical))
        var *gs = unwrap!(self._cg->tu)->global_scope
        if subst != &null
            || elem == &null
            || w == &null
            || !w->is_dependent()
            || w->args.size() != 1
            || is_null_addr(gs) {
            return self._spell._type(want, subst)
        }

        var *sd? = gs->well_known()->get(WellKnownType::Slice)
        if sd == &null || Speller::rep(decl_pattern(w->decl)) != Speller::rep(sd) {
            return self._spell._type(want, subst)
        }

        // east const, as Speller writes it: `int* const` for a pointer element
        var cq = if (canon_has_const(*w->args.get(0)) && !canon_has_const(elem)) => (" const")
                 else => ""
        return self._spell.qual_name(sd) + "<" + self._spell.type_specifier(
            elem,
        ) + cq + ">"
    }

    /// `[T;]` or `[T]` where `[const T;]` is wanted: Sema's const view
    /// (Conversion::views_as_const_slice). C++ has no conversion between
    /// two Slice instances, so it is spelled as the target's `(data, len)`
    /// construction over the source's storage, inside a lambda so the
    /// source is evaluated once. A `[const T;]` parameter of a generic
    /// callee (`fn <T> f(s: [const T;])`, `[T]::from_slice`) is spelled
    /// through the call's instance `subst`, as _array_view does: C++
    /// deduces no template argument through the conversion. A source of
    /// the enclosing generic's element (`[T;]` in `fn <T>`) is viewed the
    /// same way: no instance of T gives C++ a conversion between the two
    /// Slices either. True when it emitted.
    priv fn _const_slice_view(self, e: *Expr?, want: *Type?, subst: *InstanceEntry?) -> bool {
        if e == &null || want == &null || e->type_ == &null || want->canonical == &null {
            return false
        }

        var *have? = dyn_cast_if_present<RecordType>(canon_unqual(e->type_))
        var *w? = dyn_cast_if_present<RecordType>(canon_unqual(want->canonical))
        if have == &null || w == &null || have == w {
            return false
        }

        if have->args.size() != 1 || w->args.size() != 1 || !canon_has_const(*w->args.get(0)) {
            return false
        }

        // a source already of const elements is the target once
        // substituted, and needs no view
        if canon_has_const(*have->args.get(0)) {
            return false
        }

        // A dependent target with an instance is the callee's, which only a
        // Slice target spells through `subst`. Without one only a source of
        // the enclosing generic's elements reaches it (_view_type spells it).
        if w->is_dependent() {
            var spelled = if (subst != &null) => (self._slice_in(w, subst))
                          else => have->is_dependent()
            if !spelled {
                return false
            }
        }

        var *gs = unwrap!(self._cg->tu)->global_scope
        if is_null_addr(gs) {
            return false
        }

        var *sd? = gs->well_known()->get(WellKnownType::Slice)
        var *vd? = gs->well_known()->get(WellKnownType::Vector)
        if sd == &null || Speller::rep(decl_pattern(w->decl)) != Speller::rep(sd) {
            return false
        }

        var *hp? = Speller::rep(decl_pattern(have->decl))
        var s    = LowerTargets::forward_param()
        var acc  = ""
        if hp == Speller::rep(sd) {
            var two = gs->well_known()->two_word()
            // The two-word slice's are accessors, not fields.
            var call = if (two) => ("()") else => ""
            acc = s.copy() + "." + LangMembers::slice_data(
                two,
            ) + call + ", " + s + "." + LangMembers::slice_count(two) + call
        } else if vd != &null && hp == Speller::rep(vd) {
            // The two-word Vector converts through its own `op as`.
            if gs->well_known()->two_word() {
                return false
            }

            acc = s.copy() + ".data(), " + s + ".size()"
        } else {
            return false
        }

        self._cg->out()->spell(
            e->range,
            "([](auto const& " + s + ") noexcept { return " + self._view_type(
                unwrap!(want),
                subst,
                *have->args.get(0),
            ) + "(" + acc + "); }(",
        )

        self.emit(e)
        self._cg->out()->spell(e->range, "))")
        return true
    }

    prot fn _cast_to(self, t: *Type, e: *Expr, const kind: string, subst: *InstanceEntry? = null) {
        // A target that names a C++ class's private/protected member type
        // (the iterator `find()` returns, compared through a free
        // `operator==`) cannot be spelled: clang refuses the name. Its cast
        // only restates a conversion C++ makes itself, except a lowering's
        // move, said here with a clang builtin and no name (no <utility> needed).
        if kind == "static_cast" && self._spell.names_hidden_member(t) {
            var *tc? = canon_unqual(t->canonical)
            if tc != &null && isa<CXXRValueRefType>(tc) && e->is_lvalue() {
                self._cg->out()->spell(
                    e->range,
                    "([]<class T>(T& " + LowerTargets::forward_param() + ") -> T&& { return static_cast<T&&>(" + LowerTargets::forward_param() + "); }(",
                )

                self.emit(e)
                self._cg->out()->spell(e->range, "))")
            } else {
                self.emit(e)
            }

            return
        }

        var held = if (kind == "static_cast") => (self._raw_as_fn(e, t)) else => ""
        self._cg->out()->spell(
            e->range,
            kind.copy() + "<" + self._spell._type(t, subst) + ">(" + held,
        )

        if self._arr_alias_read(e) {
            self._arr_ptr_wrap(e)
        } else {
            self.emit(e)
        }

        self._cg->out()->spell(
            e->range,
            if (held.size() > 0) => ("}))") else => ")",
        )
    }

    prot fn _type_is_builtin_int(self, t: *Type?) -> bool {
        return self._builtin_int_of(t) != &null
    }

    /// `t`'s builtin integer type, through aliases and cv; null when it is
    /// not one.
    prot fn _builtin_int_of(self, t: *Type?) -> *BuiltinType? {
        if t == &null {
            return &null
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        var *u? = canon_unqual(c)
        if u == &null || !isa<BuiltinType>(u) {
            return &null
        }

        var *b = cast<BuiltinType>(u)
        if !b->info()->is_integer() {
            return &null
        }

        return b
    }

    /// `e` is the `&null` literal, through parentheses or an implicit retyping.
    priv fn _is_null_literal(self, e: *Expr) -> bool {
        var *x = e
        while !is_null_addr(x) {
            var *pe? = dyn_cast<ParenExpr>(x)
            if pe != &null {
                x = pe->inner
                continue
            }

            // Sema's own implicit retyping of the literal to the target.
            var *tc? = dyn_cast<TypeCastExpr>(x)
            if tc != &null && !is_null_addr(tc->operand) && isa<NullLiteralExpr>(tc->operand) {
                return true
            }

            break
        }

        return !is_null_addr(x) && isa<NullLiteralExpr>(x)
    }

    /// The written target is the result type (invariant 15). Which C++ cast:
    /// `as const` -> const_cast, `as unsafe` -> reinterpret_cast (a C-style
    /// cast when it drops a pointee qualifier), otherwise static_cast. The
    /// checked downcast is _checked_downcast's; the asserting one arrives
    /// expanded by OperatorLowering (Compiler/Spec/Panic.md#crashes-are-not-panics) around a `dynamic_only`
    /// cast, spelled `dynamic_cast` as is; a user `op as` or a converting
    /// ctor is OperatorLowering's.
    prot fn _cast(self, n: *TypeCastExpr) {
        if n->checked_downcast {
            self._checked_downcast(n)
            return
        }

        if n->asserting_downcast {
            self._ice(
                n->range,
                "EmitIR: an asserting downcast reached codegen unexpanded; OperatorLowering owns its check",
            )

            return
        }

        if n->dynamic_only {
            self._cast_to(n->target, n->operand, "dynamic_cast")
            return
        }

        // A prvalue CopyMoveLowering wrapped to carry the parameter it is
        // passed to (TypeCastExpr::hand): the value itself wherever it is
        // not that parameter's argument (EmitIR::_value_arg).
        if n->hand != &null
            && !is_null_addr(n->target)
            && n->target->canonical != &null
            && !isa_and_present<CXXRValueRefType>(n->target->canonical) {
            self.emit(n->operand)
            return
        }

        // CopyMoveLowering's move that the instance decides. The helper
        // deduces the type from the operand, so the target is not read: an
        // untyped name's has no canonical (CopyMoveLowering::
        // _untyped_instance_move).
        if n->instance_move {
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::instance_move() + "(",
            )

            self.emit(n->operand)
            self._cg->out()->spell(n->range, ")")
            return
        }

        // `move(x)` into a member whose overload the instance picks: asked by
        // address, so only a set with no member template can answer, and
        // any other one gets the temporary.
        if n->taker != &null && n->taker_of != &null {
            var ts = self._spell._type(canon_unqual(n->operand->type_))
            self._cg->out()->spell(
                n->range,
                "::" + LowerTargets::move_to() + "<requires { ::" + LowerTargets::takes_rvalue() + "<" + ts + ">(&" + self._spell._type(
                    n->taker_of,
                ) + "::",
            )

            self._member_name(unwrap!(n->taker))
            self._cg->out()->spell(n->range, "); }, " + ts + ">(")
            self._cast_to(n->target, n->operand, "static_cast")
            self._cg->out()->spell(n->range, ")")
            return
        }

        // A lowering's move, `x as T&&`, or borrow, `x as const T&` (a `??`
        // read in place, CoalesceLowering). Never written by the user (Kairo
        // has no reference types), always a record, always static_cast.
        if !is_null_addr(n->target)
            && n->target->canonical != &null
            && (isa_and_present<CXXRValueRefType>(n->target->canonical)
                || isa_and_present<CXXLValueRefType>(n->target->canonical)) {
            if !isa_and_present<CXXRValueRefType>(n->target->canonical)
                || !self._taken_fill(n->operand) {
                self._cast_to(n->target, n->operand, "static_cast")
            }

            return
        }

        if self._lane_cast(n) {
            return
        }

        // `a as [T;]` on an array: the same view an implicit site gets.
        if self._array_view(n->operand, n->target, &null)
            || self._const_slice_view(n->operand, n->target, &null) {
            return
        }

        // `f as fn(...)`: CastTyping's rung 5b'' accepted it as the implicit
        // conversion, so it lowers as one: an effect-widening wrap where
        // the panic results differ, the exactness static_cast otherwise.
        if n->mode != CastMode::Unsafe
            && !n->reinterpret
            && !is_null_addr(n->target)
            && n->target->canonical != &null
            && n->operand->type_ != &null
            && isa_and_present<FunctionPointerType>(
                canon_unqual(n->operand->type_),
            ) {
            var *tfn? = self._nullable_inner(canon_unqual(n->target->canonical))

            if tfn == &null {
                tfn = canon_unqual(n->target->canonical)
            }

            if isa_and_present<FunctionPointerType>(tfn) {
                self._value(n->operand, n->target)
                return
            }
        }

        // A raw `unsafe fn` reinterpreted. A function's name is first the pointer
        // of the name's own type: an entry that takes a `const T` parameter by
        // value where the function takes a reference (_fn_ref_adapter). A `?`
        // target is a class, which the pointer converts to after the retype.
        if (n->mode == CastMode::Unsafe || n->reinterpret)
            && !is_null_addr(n->target)
            && n->target->canonical != &null
            && self._is_raw_fn(n->operand->type_) {
            var *held? = self._nullable_inner(
                canon_unqual(n->target->canonical),
            )

            var named = self._fn_ref_decl(n->operand) != &null
                || self._fn_ref_generic(n->operand) != &null
            if named || isa_and_present<FunctionPointerType>(held) {
                var to = self._spell._type(n->target, &null)
                var pre = if (held != &null) => ("static_cast<" + to.copy() + ">(reinterpret_cast<" + self._spell._type(unwrap!(held)) + ">(")
                          else => ("reinterpret_cast<" + to.copy() + ">(")
                self._cg->out()->spell(n->operand->range, pre)
                self._value(n->operand, n->operand->type_)
                self._cg->out()->spell(
                    n->operand->range,
                    if (held != &null) => ("))") else => ")",
                )

                return
            }
        }

        // `x as T?` from a T (TypeCastExpr::nullable_wrap): the implicit wrap
        // written out, so it lowers as the implicit site does, for a record too
        if n->nullable_wrap {
            self._value(n->operand, n->target)
            return
        }

        var src_rec = self._record_operand(n->operand)
        // `null as T?`: OperatorLowering has turned the literal into the
        // Null<T> variant, which is already the target's null, so the
        // identity static_cast below is well-formed.
        if src_rec
            && !self._type_is_pointer(n->operand->type_)
            && !isa<VariantInitExpr>(n->operand) {
            self._ice(
                n->range,
                "EmitIR: `as` on a record value; OperatorLowering owns op as / ctor casts",
            )
        }

        var kind = "static_cast"
        if n->mode == CastMode::Const {
            kind = "const_cast"
        }

        // CastTyping's reinterpret rung, whatever the spelling: `v as usize
        // as c::HANDLE` reinterprets as `as unsafe *void` does. A lowering's
        // cast never ran CastTyping, so its mode is the whole verdict.
        var reinterp = n->mode == CastMode::Unsafe || n->reinterpret
        if reinterp {
            kind = "reinterpret_cast"
        }

        // `p as usize` reads the address (casting.mdx). static_cast from a
        // pointer to an integer is ill-formed C++; reinterpret_cast is the
        // one cast that takes it, whatever the pointee's cv (CastTyping lets
        // only usize through, so the target always holds the whole address).
        if self._type_is_pointer(n->operand->type_) && self._type_is_builtin_int(n->target) {
            kind = "reinterpret_cast"
        }

        // `as unsafe *B` between a class and its base (CastTyping's
        // base_adjust): the base subobject's address, which only
        // static_cast computes. A reinterpret is right for a first base at
        // offset 0 and silently wrong for every other one.
        if n->base_adjust {
            kind = "static_cast"
        }

        // A pointer retyped to a pointer to an unrelated NON-class pointee
        // (`*const u8` as `*const c_char`) is no static_cast in C++: only
        // void* and class-hierarchy pointers convert that way.
        if kind == "static_cast"
            && !n->base_adjust
            && self._type_is_pointer(n->operand->type_)
            && self._type_is_pointer(n->target)
            && (self._scalar_pointee(n->operand->type_) && self._scalar_pointee(n->target)
                || self._atomic_retyped(n->operand->type_, n->target)) {
            kind = "reinterpret_cast"
        }

        // The same cast on an operand typed only per instance (a duck call's
        // result, `self.dyn()->x`): Sema cannot see a pointer, so the scalar
        // pair above is missed and static_cast would be ill-formed in the
        // instance that retypes `const u8 *` as `const char *`. A C-style cast
        // picks the right one per instance.
        var dep_opnd = n->operand->type_ == &null
            || unwrap!(n->operand->type_)->is_dependent()
            || unwrap!(n->operand->type_)->is_instantiation_dependent()
        if kind == "static_cast"
            && !n->base_adjust
            && dep_opnd
            && self._type_is_pointer(n->target)
            && self._scalar_pointee(n->target)
            && !self._is_null_literal(n->operand) {
            self._cg->out()->spell(
                n->operand->range,
                "(" + self._spell._type(n->target, &null) + ")(",
            )

            self.emit(n->operand)
            self._cg->out()->spell(n->operand->range, ")")
            return
        }

        // `as unsafe *R` with the operand or the target typed only per
        // instance (a duck call's result, a CRTP `(unsafe &self) as unsafe
        // *T`): CastTyping cannot see whether the records are related, so no
        // base_adjust, and reinterpret_cast is silently wrong in every
        // instance where they are: a non-first base is at an offset (a
        // DeclContext inside a ClassDecl, a mixin inside a parser). A C-style
        // cast is static_cast where the instance's classes are related and
        // reinterpret_cast where not: what base_adjust gives a non-dependent
        // cast.
        var dep_tgt = !is_null_addr(n->target)
            && (n->target->is_dependent() || n->target->is_instantiation_dependent())
        if kind == "reinterpret_cast"
            && reinterp
            && !n->base_adjust
            && (dep_opnd || dep_tgt)
            && self._type_is_pointer(n->target)
            && !self._scalar_pointee(n->target)
            && !self._is_null_literal(n->operand) {
            self._cg->out()->spell(
                n->operand->range,
                "(" + self._spell._type(n->target, &null) + ")(",
            )

            self.emit(n->operand)
            self._cg->out()->spell(n->operand->range, ")")
            return
        }

        // `&null as unsafe *T` (O28d): `nullptr` is a std::nullptr_t, which
        // reinterpret_cast refuses to retype as a pointer; static_cast is the
        // null pointer conversion.
        if reinterp && self._is_null_literal(n->operand) {
            kind = "static_cast"
        }

        // A pointer cast between two Kairo types that C++ spells as one (the
        // `unsafe` mark is Kairo's alone) changes nothing, and unlike a
        // reinterpret_cast it is a constant expression: an eval string's
        // `data()` is such a read. Only where the backend may evaluate it: a
        // run-time operand can be a C++ expression whose own type differs
        // from its Kairo one (const char * for a u8 pointer), which only a
        // reinterpret_cast converts.
        if kind == "reinterpret_cast"
            && self._in_eval()
            && self._one_pointer_spelling(n->operand->type_, n->target) {
            kind = "static_cast"
        }

        // reinterpret_cast cannot cast away qualifiers, and `as unsafe *` is
        // the one Kairo spelling that drops them (the written cast already
        // passed the unsafe-context check). A C-style cast is the one C++
        // cast that both retypes and drops cv. Between two UNRELATED classes
        // it would pick reinterpret_cast anyway, but the pair still goes
        // through `const volatile void *` first so the bits are all that
        // survive whatever clang decides relates them.
        if reinterp && self._drops_quals(n->operand->type_, n->target) {
            // Unless the two are related (base_adjust): then the C-style
            // cast's static_cast is exactly the adjustment wanted.
            var bridge = self._record_pointee(n->operand->type_)
                && self._record_pointee(n->target)
                && !n->base_adjust
            self._cg->out()->spell(
                n->operand->range,
                "(" + self._spell._type(n->target, &null) + ")(",
            )

            if bridge {
                self._cg->out()->spell(
                    n->operand->range,
                    "(const volatile void *)(",
                )
            }

            self.emit(n->operand)
            if bridge {
                self._cg->out()->spell(n->operand->range, ")")
            }

            self._cg->out()->spell(n->operand->range, ")")
            return
        }

        // `pd as *B?` from a `*D?`: the implicit conversion written out,
        // so the same null-keeping wrap.
        if kind == "static_cast"
            && (n->mode == CastMode::Default || n->mode == CastMode::Static)
            && self._nullable_convert(n->operand, n->target, &null) {
            return
        }

        // `v as E?` from an integer, `e as u8?` from a plain enum: the cast
        // is to the inner type, which then converts to the nullable.
        // Null<E> has no constructor from E's underlying integer (nor
        // Null<u8> from an enum class), so the one-step static_cast
        // into it is a C++ error. A closed enum's check has already
        // wrapped the operand (OperatorLowering), so it still runs first.
        if kind == "static_cast" && !is_null_addr(n->target) && n->target->canonical != &null {
            var *inner? = self._nullable_inner(
                canon_unqual(n->target->canonical),
            )

            var into_enum = inner != &null
                && self._is_plain_enum(inner)
                && self._type_is_builtin_int(n->operand->type_)
            var from_enum = inner != &null
                && self._is_plain_enum(n->operand->type_)
                && self._type_is_builtin_int(inner)
            if into_enum || from_enum {
                self._cg->out()->spell(
                    n->operand->range,
                    "static_cast<" + self._spell._type(
                        n->target,
                        &null,
                    ) + ">(static_cast<" + self._spell._type(inner, &null) + ">(",
                )

                self.emit(n->operand)
                self._cg->out()->spell(n->operand->range, "))")
                return
            }
        }

        if kind == "static_cast" && self._fp_to_int(n) {
            return
        }

        if kind == "static_cast" && self._int_to_float(n) {
            return
        }

        if kind == "static_cast" && self._f16_bf16(n) {
            return
        }

        self._cast_to(n->target, n->operand, kind)
    }

    /// A float `as` an integer truncates toward zero and saturates: NaN is
    /// 0, a value at or past a bound is that bound's extreme (casting.mdx,
    /// "Float to integer"). A C++ static_cast is undefined there, so the
    /// cast is a lambda called on the operand, which evaluates it once and
    /// is a constant expression, so a constant operand folds and an eval
    /// cast gets the same answer:
    ///
    ///     [](F x) noexcept -> I { return x != x ? 0 : x >= HI ? MAX
    ///                                    : x <= LO ? MIN : static_cast<I>(x); }(e)
    ///
    /// `HI` is 2^(N-1) for a signed N-bit target and 2^N for an unsigned
    /// one, `LO` -2^(N-1) or 0, each exact in `F`; a bound past `F`'s
    /// largest finite value is its infinity, which only the infinity
    /// reaches. A signed `MIN` is the double -2^(N-1) converted (exact and
    /// in range for every builtin width) and `MAX` its complement; an
    /// unsigned `MAX` is -1 converted. A nullable target (`x as i32?`)
    /// clamps to its inner type and converts that. True when the cast was spelled;
    /// false for any other pair (a corelib float, a dependent or a
    /// non-builtin type), which keeps the plain cast.
    ///
    /// ### Parameters
    /// - `n`: an `as` whose kind is static_cast.
    ///
    /// ### Returns
    /// Whether the cast was emitted here.
    priv fn _fp_to_int(self, n: *TypeCastExpr) -> bool {
        if n->mode != CastMode::Default && n->mode != CastMode::Static {
            return false
        }

        // `x as i32?` clamps to the inner type, then converts.
        var *src?   = self._builtin_of(n->operand->type_)
        var *dst?   = self._builtin_of(n->target)
        var *inner? = n->target
        if dst == &null && !is_null_addr(n->target) && n->target->canonical != &null {
            inner = self._nullable_inner(canon_unqual(n->target->canonical))
            dst   = self._builtin_of(inner)
        }

        if src == &null || dst == &null {
            return false
        }

        // The float's exponent bound: every finite value is below 2^emax
        // (the IEEE formats' bias + 1; x87's is binary128's). A half-width
        // float is widened to f32 first, which is exact and keeps every
        // answer: the lambda's parameter is then a float, and the x86
        // backend at -O0 passes a `__bf16` call result as an argument wrong.
        var emax: usize = 0
        var wide        = false
        match src->builtin {
            case BuiltinKind::F16, BuiltinKind::BF16 {
                emax = 128
                wide = true
            } case BuiltinKind::F32 {
                emax = 128
            } case BuiltinKind::F64 {
                emax = 1024
            } case BuiltinKind::F80, BuiltinKind::F128 {
                emax = 16384
            } default {
                return false
            }
        }

        match dst->builtin {
            case BuiltinKind::I8,   BuiltinKind::I16,  BuiltinKind::I32,   BuiltinKind::I64,
                 BuiltinKind::I128, BuiltinKind::I256, BuiltinKind::I512,  BuiltinKind::U8,
                 BuiltinKind::U16,  BuiltinKind::U32,  BuiltinKind::U64,   BuiltinKind::U128,
                 BuiltinKind::U256, BuiltinKind::U512, BuiltinKind::USize, BuiltinKind::ISize {
                if dst->size_bits == 0 {
                    return false
                }
            } default {
                return false
            }
        }

        var sgn = dst->info()->is_signed()
        var k   = (if (sgn) => (dst->size_bits - 1) else => dst->size_bits) as usize // builtin width
        var ft = if (wide) => (builtin_info(BuiltinKind::F32)->cxx.copy())
                 else => src->cxx_emission()
        var it = self._spell._type(inner, &null)
        var x  = LowerTargets::fp_to_int_param()
        var hi = if (k >= emax) => ("static_cast<" + ft + ">(" + LowerTargets::float_inf(
                     "",
                 ) + "())")
                 else => "static_cast<" + ft + ">(0x1p" + f"{k}" + ")"
        var lo = if (sgn) => ("-" + hi) else => "static_cast<" + ft + ">(0)"
        var mn = if (sgn) => ("static_cast<" + it + ">(-0x1p" + f"{k}" + ")")
                 else => "static_cast<" + it + ">(0)"
        var mx = if (sgn) => ("static_cast<" + it + ">(~" + mn + ")")
                 else => "static_cast<" + it + ">(-1)"
        var wrap = inner != n->target
        if wrap {
            self._cg->out()->spell(
                n->operand->range,
                "static_cast<" + self._spell._type(n->target, &null) + ">(",
            )
        }

        self._cg->out()->spell(
            n->operand->range,
            "[](" + ft + " " + x + ") noexcept -> " + it + " { return " + x + " != " + x + " ? static_cast<" + it + ">(0) : " + x + " >= " + hi + " ? " + mx + " : " + x + " <= " + lo + " ? " + mn + " : static_cast<" + it + ">(" + x + "); }(",
        )

        if wide {
            self._cg->out()->spell(
                n->operand->range,
                "static_cast<" + ft + ">(",
            )
        }

        self.emit(n->operand)
        if wide {
            self._cg->out()->spell(n->operand->range, ")")
        }

        self._cg->out()->spell(n->operand->range, ")")
        if wrap {
            self._cg->out()->spell(n->operand->range, ")")
        }

        return true
    }

    /// An integer `as` bf16 rounds once, to nearest even. LLVM lowers an
    /// integer-to-bfloat conversion through f32 wherever bfloat arithmetic is
    /// not native, which rounds twice for an integer wider than f32's 24-bit
    /// significand (2^30 + 2^22 + 1 becomes 2^30, not 2^30 + 2^23), and a
    /// 128-bit source has no runtime routine at all: AArch64 instruction
    /// selection aborts on it, as i686's does on a 64-bit one. So the cast is
    /// a lambda that keeps the magnitude's top 24 bits with every bit below
    /// them folded into the lowest (a sticky bit), converts that to f32, which
    /// is exact, and rounds the f32 to bf16 once. 24 bits is bf16's 8 plus at
    /// least 2, so the sticky bit breaks every tie the dropped bits would:
    ///
    ///     [](I x) noexcept -> __bf16 { U m = |x|; int s = W - clz(m) - 24;
    ///         if (s > 0) m = (m >> s | (m & (2^s - 1)) != 0) << s;
    ///         return static_cast<__bf16>(+-static_cast<float>(m)); }(e)
    ///
    /// Taken for a builtin integer source of 32 bits or more; a narrower one
    /// is exact in f32 and keeps the plain conversion, as does an operand
    /// typed only per instance.
    ///
    /// Where x87 is the only float unit an integer of at most 64 bits with
    /// more bits than f32's or f64's significand goes through the float
    /// routines, `::__kairo_li2f<double>(e)`: x87 loads it exactly and the
    /// backend leaves it in the register unrounded, so the plain cast compares
    /// unequal to its own stored value. A wider one is a library call that
    /// rounds once.
    ///
    /// A nullable target (`x as bf16?`) converts to its inner type first.
    /// True when the cast was spelled; false for any other pair.
    ///
    /// ### Parameters
    /// - `n`: an `as` whose kind is static_cast.
    ///
    /// ### Returns
    /// Whether the cast was emitted here.
    priv fn _int_to_float(self, n: *TypeCastExpr) -> bool {
        if n->mode != CastMode::Default && n->mode != CastMode::Static {
            return false
        }

        var *dst?   = self._builtin_of(n->target)
        var *inner? = n->target
        if dst == &null && !is_null_addr(n->target) && n->target->canonical != &null {
            inner = self._nullable_inner(canon_unqual(n->target->canonical))
            dst   = self._builtin_of(inner)
        }

        if dst == &null {
            return false
        }

        // The widest integer the plain cast converts with at most one rounding.
        var plain: u64 = 31
        var x87        = self._cg->opts.x87_only
        if x87 && dst->builtin == BuiltinKind::F32 {
            plain = 24
        } else if x87 && dst->builtin == BuiltinKind::F64 {
            plain = 53
        } else if dst->builtin == BuiltinKind::BF16 {
            x87 = false
        } else {
            return false
        }

        var *st?  = n->operand->type_
        var *src? = self._builtin_of(st)
        if src == &null
            || !src->info()->is_integer()
            || (src->size_bits as u64) <= plain
            || (x87 && src->size_bits > 64) {
            return false
        }

        var bf   = self._spell._type(inner, &null)
        var fl   = builtin_info(BuiltinKind::F32)->cxx.copy()
        var x    = LowerTargets::fp_to_int_param()
        var wrap = inner != n->target
        if wrap {
            self._cg->out()->spell(
                n->operand->range,
                "static_cast<" + self._spell._type(n->target, &null) + ">(",
            )
        }

        if x87 {
            self._cg->out()->spell(
                n->operand->range,
                "::" + LowerTargets::lane_helper("i2f") + "<" + bf + ">(",
            )

            self.emit(n->operand)
            self._cg->out()->spell(
                n->operand->range,
                if (wrap) => ("))") else => ")",
            )

            return true
        }

        // Every name the body declares is reserved, so no macro of an
        // imported header can reach it.
        var u    = self._spell.wrap_carrier(st)
        var w    = f"{Speller::int_width(st)}"
        var sgn  = src->info()->is_signed()
        var body = ""
        body.push_string(
            u.copy() + " __kairo_bm = static_cast<" + u + ">(" + x + "); ",
        )

        if sgn {
            body.push_string("bool __kairo_bn = " + x + " < 0; ")
            body.push_string(
                "if (__kairo_bn) { __kairo_bm = static_cast<" + u + ">(0) - __kairo_bm; } ",
            )
        }

        body.push_string(
            "int __kairo_bs = " + w + " - __builtin_clzg(__kairo_bm, " + w + ") - 24; ",
        )

        body.push_string(
            "if (__kairo_bs > 0) { __kairo_bm = (__kairo_bm >> __kairo_bs | static_cast<" + u + ">(",
        )

        body.push_string(
            "(__kairo_bm & ((static_cast<" + u + ">(1) << __kairo_bs) - static_cast<" + u + ">(1))) != 0))",
        )

        body.push_string(" << __kairo_bs; } ")
        body.push_string(
            fl.copy() + " __kairo_bf = static_cast<" + fl + ">(__kairo_bm); ",
        )

        if sgn {
            body.push_string(
                "return static_cast<" + bf + ">(__kairo_bn ? -__kairo_bf : __kairo_bf);",
            )
        } else {
            body.push_string("return static_cast<" + bf + ">(__kairo_bf);")
        }

        self._spell_shifts(
            n->operand,
            "[](" + self._spell._type(
                st,
                &null,
            ) + " " + x + ") noexcept -> " + bf + " { " + body + " }(",
        )

        self.emit(n->operand)
        self._cg->out()->spell(n->operand->range, ")")
        if wrap {
            self._cg->out()->spell(n->operand->range, ")")
        }

        return true
    }

    /// `f16 as bf16` and `bf16 as f16`: clang has no direct conversion
    /// between the two half-width formats. Both widen to f32 exactly, so the
    /// cast goes through f32 and rounds once. A nullable target converts to
    /// its inner type first. True when the cast was spelled; false for any
    /// other pair.
    ///
    /// ### Parameters
    /// - `n`: an `as` whose kind is static_cast.
    ///
    /// ### Returns
    /// Whether the cast was emitted here.
    priv fn _f16_bf16(self, n: *TypeCastExpr) -> bool {
        if n->mode != CastMode::Default && n->mode != CastMode::Static {
            return false
        }

        var *dst?   = self._builtin_of(n->target)
        var *inner? = n->target
        if dst == &null && !is_null_addr(n->target) && n->target->canonical != &null {
            inner = self._nullable_inner(canon_unqual(n->target->canonical))
            dst   = self._builtin_of(inner)
        }

        var *src? = self._builtin_of(n->operand->type_)
        if src == &null || dst == &null {
            return false
        }

        var half = (src->builtin == BuiltinKind::F16 && dst->builtin == BuiltinKind::BF16)
            || (src->builtin == BuiltinKind::BF16 && dst->builtin == BuiltinKind::F16)
        if !half {
            return false
        }

        var fl   = builtin_info(BuiltinKind::F32)->cxx.copy()
        var wrap = inner != n->target
        if wrap {
            self._cg->out()->spell(
                n->operand->range,
                "static_cast<" + self._spell._type(n->target, &null) + ">(",
            )
        }

        self._cg->out()->spell(
            n->operand->range,
            "static_cast<" + self._spell._type(inner, &null) + ">(static_cast<" + fl + ">(",
        )

        self.emit(n->operand)
        self._cg->out()->spell(n->operand->range, "))")
        if wrap {
            self._cg->out()->spell(n->operand->range, ")")
        }

        return true
    }

    /// spell() of `text` with each `<<` and `>>` in it one shift token:
    /// spell() alone reads a `>>` not between spaces as a template's two
    /// closing `>`.
    priv fn _spell_shifts(self, at: *Expr, const text: string) {
        var n           = text.size()
        var i:   usize  = 0
        var seg: string = ""
        while i < n {
            var c = text.data()[i]
            if (c == ('<' as u8) || c == ('>' as u8)) && i + 1 < n && text.data()[i + 1] == c {
                self._cg->out()->spell(at->range, seg)
                self._cg->out()->shift(at->range, c == ('<' as u8))
                seg = ""
                i += 2
                continue
            }

            seg.push(c)
            i += 1
        }

        self._cg->out()->spell(at->range, seg)
    }

    /// The builtin `t` is, through sugar and cv, or null.
    priv fn _builtin_of(self, t: *Type?) -> *BuiltinType? {
        if t == &null || t->is_dependent() || t->is_instantiation_dependent() {
            return &null
        }

        var *c? = if (t->canonical != &null) => (t->canonical) else => t
        var *u? = canon_unqual(c)
        if u == &null || !isa<BuiltinType>(u) {
            return &null
        }

        return cast<BuiltinType>(u)
    }

    /// `t` is a plain (non-ADT) enum, Kairo's or a C/C++ one.
    priv fn _is_plain_enum(self, t: *Type?) -> bool {
        return DeclFacts::plain_enum_of(t) != &null
    }

    /// `p as (*D)?` (casting.md, the checked downcast): `dynamic_cast<D*>`,
    /// and its null pointer is the NULL nullable, not a present one holding
    /// nullptr (Stage 1 storage is tagged, Compiler/Spec/Nullables.md#the-library-type). A lambda called
    /// on the spot binds the result once and is an expression everywhere a
    /// cast is, a namespace-scope initializer included:
    ///
    ///   [](D* __kairo_dc) noexcept -> N { return __kairo_dc ? N(__kairo_dc) : N(); }(dynamic_cast<D*>(p))
    ///
    /// `N()` is Null's null (AdtRole::NullDefault). With the pointer
    /// niche (G2b) this becomes the dynamic_cast alone.
    priv fn _checked_downcast(self, n: *TypeCastExpr) {
        var *tc? = n->target->canonical
        var *nt? = if (tc != &null
                             && canon_unqual(tc) != &null
                             && isa_and_present<NullableType>(canon_unqual(tc))) => (cast<NullableType>(
                             unwrap!(canon_unqual(tc)),
                         ) as *NullableType?)
                         else => &null
        if nt == &null {
            self._ice(
                n->range,
                "EmitIR: a checked downcast whose target is no nullable; CastTyping gate failure",
            )

            return
        }

        var big = self._spell._type(n->target, &null)
        var ptr = self._spell._type(nt->inner, &null)
        var v   = LowerTargets::checked_downcast_value()
        var nx  = if (self._cg->opts.unwind) => ("") else => " noexcept"
        self._cg->out()->spell(
            n->range,
            "[](" + ptr + " " + v + ")" + nx + " -> " + big + " { return " + v + " ? " + big + "(" + v + ") : " + big + "(); }(dynamic_cast<" + ptr + ">(",
        )

        self.emit(n->operand)
        self._cg->out()->spell(n->range, "))")
    }

    /// True when some pointee level of `src` carries a qualifier the same
    /// level of `dst` lacks. Walks while both sides are pointers, so
    /// `*const u8 -> *void` is a drop at the first level although the
    /// pointees differ, and an integer source never is.
    priv fn _drops_quals(self, src: *Type?, dst: *Type?) -> bool {
        if src == &null || dst == &null {
            return false
        }

        var *s?      = if (src->canonical != &null) => (src->canonical) else => src
        var *d?      = if (dst->canonical != &null) => (dst->canonical) else => dst
        var lvl: i32 = 0
        while true {
            var *su? = canon_unqual(s)
            var *du? = canon_unqual(d)
            if su == &null || du == &null {
                return false
            }

            if su->kind != TypeKind::PointerType || du->kind != TypeKind::PointerType {
                return false
            }

            s = cast<PointerType>(su)->pointee
            d = cast<PointerType>(du)->pointee
            if (canon_quals(s) & ~canon_quals(d)) != 0 {
                return true
            }

            // Adding a qualifier two or more pointers deep (`char**` ->
            // `const char**`) is "casting away" to reinterpret_cast too: a
            // qualification conversion needs const at every level between
            // (SI2).
            lvl = lvl + 1
            if lvl >= 2 && (canon_quals(d) & ~canon_quals(s)) != 0 {
                return true
            }
        }
    }

    /// Both are pointers and at some level one points to an `atomic T` where
    /// the other does not: two unrelated classes to C++.
    priv fn _atomic_retyped(self, a: *Type?, b: *Type?) -> bool {
        var *s? = if (a != &null) => (canon_unqual(a->canonical)) else => &null
        var *d? = if (b != &null) => (canon_unqual(b->canonical)) else => &null
        while isa_and_present<PointerType>(s) && isa_and_present<PointerType>(d) {
            var *sp? = cast<PointerType>(unwrap!(s))->pointee->canonical
            var *dp? = cast<PointerType>(unwrap!(d))->pointee->canonical
            if canon_has_atomic(sp) != canon_has_atomic(dp) {
                return true
            }

            s = canon_unqual(sp)
            d = canon_unqual(dp)
        }

        return false
    }

    /// Both are pointers and C++ spells them as the same type. Read as
    /// values: a pointer field of a `const self` is `T *const`, which a
    /// `T *` result takes by copy.
    priv fn _one_pointer_spelling(self, a: *Type?, b: *Type?) -> bool {
        var *va? = self._value_type(a)
        var *vb? = self._value_type(b)
        return self._type_is_pointer(va)
            && self._type_is_pointer(vb)
            && self._spell._type(va, &null) == self._spell._type(vb, &null)
    }

    /// True when `t` is a pointer whose pointee is a non-void builtin
    /// scalar (`*const u8`, `*c_char`).
    priv fn _scalar_pointee(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null || c->kind != TypeKind::PointerType {
            return false
        }

        var *p? = canon_unqual(cast<PointerType>(c)->pointee)
        if p != &null && p->kind == TypeKind::OpaqueFFIType { // a C++ vector type (`__m128i`)
            return true
        }

        if p == &null || p->kind != TypeKind::BuiltinType {
            return false
        }

        return cast<BuiltinType>(p)->builtin != BuiltinKind::Void
    }

    priv fn _record_pointee(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null || c->kind != TypeKind::PointerType {
            return false
        }

        var *p? = canon_unqual(cast<PointerType>(c)->pointee)
        return p != &null && p->kind == TypeKind::RecordType
    }
}
