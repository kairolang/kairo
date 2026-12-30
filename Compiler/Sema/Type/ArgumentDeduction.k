/// --- The Kairo Project ---------------- Sema/Type/ArgumentDeduction.k --- ///
///
/// Structural unification of a parameter's canonical against an
/// argument's canonical, binding the generic parameters of ONE owner.
/// Substituting the bindings back into a type is Substitution's
/// (Sema/Type/Substitution.k), which Deduction derives.
///
///   \detail
///     A parameter type like `[T]` canonicalizes to `vector(generic_param(f,
///     0))`; an argument `[i32]` to `vector(i32)`. unify walks the two in
///     lockstep and binds (f, 0) := i32. Every binding must agree; a second
///     binding of the same slot to a different type is a deduction failure,
///     not a conversion opportunity: there is no "common type" search.
///
///     At the TOP level only, a non-generic mismatch may still succeed through
///     the implicit relation (`fn f(x: i64)` called with an i32) and the
///     unification reports Converted; inside a structure it is exact or
///     nothing (aggregates never convert, lattice §4).
///
///     Deduction is a COMPONENT: one instance per candidate, discarded after
///     ranking. It reads the canonical store and writes nothing to the AST.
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

import AST::DeclFacts::{
    decl_extension_of,
    forwarding_param,
    peel_ref,
}
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    LaneQueryType,
    QUAL_CONST,
    QualifiedType,
    RecordType,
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
    ExtensionDecl,
    FunctionDecl,
    GenericParamDecl,
    InterfaceDecl,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TypeExpr,
    VectorType,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::Conversion::{
    Conversion,
    ImplicitRank,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    holds_atomic,
}
import Support::NullAddr::is_null_addr

/// Unification on top of Substitution: what the bindings are deduced
/// FROM. Substitution (Sema/Type/Substitution.k) owns the bindings and
/// the rewrite; this adds the argument side.
pub class Deduction derives Substitution {
    pub var conv: *Conversion?
    /// Some bindings came from the receiver (bind_from_extension), not from
    /// an argument. OverloadResolution then ranks an argument against its
    /// parameter with them substituted in.
    pub var seeded: bool = false
    /// How many bindings stood before the first argument was ranked: what
    /// the call wrote, and what its receiver gave.
    pub var given: usize = 0
    /// The last dependent `T&&` parameter unify() matched: how its referee
    /// matched the argument, before the category-blind cap unify() returns.
    /// It is the binding's rank for an argument known to be an rvalue, or
    /// to reach a forwarding reference (OverloadResolution::_rank_arg).
    pub var rref_rank: ImplicitRank = ImplicitRank::None

    fn Deduction(self) {
        self.conv = &null
    }

    @move fn Deduction(self, other: Self) = default

    fn Deduction(self, sc: *SemaContext, conv: *Conversion?) {
        self.sc   = sc
        self.conv = conv
        self.tu   = TypeUtil(sc)
    }

    /// `t` is known, and what the call wrote and the receiver gave do not
    /// say it: an argument bound a parameter it names.
    fn from_argument(self, t: *Type?) -> bool {
        var first = Substitution(self.sc)
        for var i: usize = 0; i < self.given; ++i {
            first.bind(
                self.bindings[i].owner,
                self.bindings[i].index,
                self.bindings[i].ty,
            )
        }

        return self.substitute(t) != &null && first.substitute(t) == &null
    }

    /// `extend <T> Vec<T>` reached through a `Vec<i64>`: T := i64, before any
    /// argument is ranked. The target is UNIFIED with the receiver, so a
    /// non-identity target (`extend <T> Vec<Box<T>>`) binds what it names and
    /// rejects a receiver it does not match (false). A class deriving a
    /// `Vec<i64>` is read as that base. No receiver binds
    /// nothing: `Vec::m(v)` deduces from its `self` argument like any other
    /// parameter.
    fn bind_from_extension(self, f: *FunctionDecl?, receiver: *Type?) -> bool {
        var *ext? = decl_extension_of(f)
        return self.bind_extension_target(
            ext,
            self.extension_receiver(ext, receiver),
        )
    }

    /// bind_from_extension for extension `ext` itself, whatever kind of
    /// member was reached through it (`Wrap<i32>::G` for `extend <T>
    /// Wrap<T> { type G = T }`).
    fn bind_extension_target(self, ext: *ExtensionDecl?, receiver: *Type?) -> bool {
        if ext == &null || self.tu.generic_params_of(ext).size() == 0 {
            return true
        }

        if receiver == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
            return true
        }

        // A dependent receiver binds as a concrete one does: `View<U>` in a
        // generic body gives `extend <T> View<T>` T := U, and `View<const U>`
        // gives it T := const U. The body is checked once, so an extension
        // whose target the receiver's shape does not meet is no candidate
        // there, whatever U is bound to in an instance.
        var *r? = canon_unqual(receiver)
        if self.unify(canon_unqual(unwrap!(ext->target)->canonical), r, false) == ImplicitRank::None {
            return false
        }

        self.seeded = true
        return true
    }

    /// An imported function template's defaulted TYPE parameter that no
    /// argument deduced takes its default, as C++ does ([temp.deduct]/5):
    /// `template <class S, class R = string_view> R sref(const S&)` called
    /// with a string is sref<string, string_view>. Without the binding the
    /// call typed as unknown (the return type stayed dependent) and the
    /// callee reached codegen unbound. In order, so a default naming an
    /// earlier parameter reads its binding; a default still dependent after
    /// that, and every value parameter (`enable_if_t<...> = 0`), stays
    /// clang's to fill (is_complete).
    fn fill_ffi_defaults(self, owner: *Decl?) {
        var gps = self.tu.generic_params_of(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) || gp->is_pack || gp->is_const_param || !gp->ffi_has_default {
                continue
            }

            if gp->default_type == &null || unwrap!(gp->default_type)->canonical == &null {
                continue
            }

            if self.lookup(owner, gp->index) != &null {
                continue
            }

            var *d? = self.substitute(unwrap!(gp->default_type)->canonical)
            if d == &null || d->is_dependent() {
                continue
            }

            self.bind(owner, gp->index, d)
        }
    }

    /// `owner`'s deduced arguments, appended to `out` in parameter order,
    /// a type pack flat (its elements, as InstanceEntry::args keeps them);
    /// false on an unbound or still-dependent binding.
    fn bound_args(self, owner: *Decl, @inout out: [*Type]) -> bool {
        var gps = self.tu.generic_params_of(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            if gp->is_pack {
                var els: [*Type]
                if !self.pack_elems(owner, gp->index, &els) {
                    return false
                }

                for var k: usize = 0; k < els.size(); ++k {
                    if els[k]->is_open_arg() {
                        return false
                    }

                    out.push(els[k])
                }

                continue
            }

            // `push` on `[Op]` in L<T>'s body binds T := Op, which is L<T>::Op
            // there: a dependent call (dep_args), as through `[T]`.
            var *b? = self.lookup(owner, gp->index)
            if b == &null || b->is_open_arg() {
                return false
            }

            out.push(b)
        }

        return true
    }

    /// Every param of `owner` has a binding.
    fn is_complete(self, owner: *Decl?) -> bool {
        return self.first_unbound(owner) == &null
    }

    /// The first param of `owner` with no binding, null when every one has
    /// one (is_complete).
    fn first_unbound(self, owner: *Decl?) -> *GenericParamDecl? {
        var gps = self.tu.generic_params_of(owner)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            if gp->is_pack { // packs deduce to "whatever arrived"; see OverloadResolution.
                continue
            }

            // An imported template's defaulted parameter is not deduced in C++
            // either: `make_unique`'s `enable_if_t<!is_array_v<T>, int> = 0`
            // is clang's to fill when it instantiates the call.
            if self.lookup(owner, gp->index) == &null {
                if gp->ffi_has_default {
                    continue
                }

                return gp
            }
        }

        return &null
    }

    /// unify() for argument `arg` of a call to `f` at parameter `param`, with
    /// the argument's category, which unify() alone never sees. An lvalue at
    /// a forwarding reference (forwarding_param) deduces from `A&`
    /// ([temp.deduct.call]/3): `S := U&`, `const U&` for a const lvalue, and
    /// `S&&` collapses to that ([dcl.ref]/6). Bound as `S := U`, `idf(c)` on
    /// `S&& idf(S&&)` was typed `U&&`, an xvalue where C++ has the lvalue
    /// `U&`, and its instance was not the one clang makes. Ranks as unify()
    /// does a dependent `T&&`: Converted, the referee's own match in
    /// rref_rank.
    fn unify_call_arg(self,
                      f:        *FunctionDecl?,
                      param:    *Type?,
                      arg:      *Type?,
                      lvalue:   bool,
                      is_const: bool) -> ImplicitRank {
        var *s? = forwarding_param(f, param)
        if !lvalue || s == &null || arg == &null {
            return self.unify(param, arg, true)
        }

        var *v? = peel_ref(arg)
        if is_const {
            v = self.sc->types->qualified(v, QUAL_CONST)
        }

        var bound = self.bind(unwrap!(s)->owner, unwrap!(s)->param_index, self.sc->types->cxx_lref(v))
        self.rref_rank = if (bound) => (ImplicitRank::Exact) else => ImplicitRank::None
        return if (bound) => (ImplicitRank::Converted) else => ImplicitRank::None
    }

    /// # unify

    /// ### Returns
    /// the rank of the match, None on failure.
    fn unify(self, param: *Type?, arg: *Type?, top: bool) -> ImplicitRank {
        if param == &null || arg == &null {
            return ImplicitRank::None
        }

        // Top-level cv is not deduced from and not deduced into
        // ([temp.deduct.call]/2): by-value `const T` against a const lvalue
        // is T := the unqualified type on both counts. A reference P looks
        // through itself first (below), so `const T&` still sees the const.
        if top && (!isa<CXXLValueRefType>(param)) && !isa<CXXRValueRefType>(param) {
            param = canon_unqual(param)
            arg   = canon_unqual(arg)
            // An argument typed by an imported `T&` result (`v[i]` on a
            // `vector<*N>`) is an lvalue of T: an expression has no reference
            // type in C++ ([expr.type]/1), so a by-value or pointer P deduces
            // from the referee. `destroy(v[i])` against `T*` is T := N.
            if arg != &null && isa<CXXLValueRefType>(arg) {
                arg = canon_unqual(cast<CXXLValueRefType>(arg)->referee)
            }

            if arg != &null && isa<CXXRValueRefType>(arg) {
                arg = canon_unqual(cast<CXXRValueRefType>(arg)->referee)
            }

            // a dependent P equal to A still has to bind: `rec(x)` with x: T
            // inside `fn <T> rec(x: T)` is T against T, and skipping the
            // walk left rec's T unbound (SC063E on a self-recursive call)
            if param == arg && (param == &null || !unwrap!(param)->is_dependent()) {
                return ImplicitRank::Exact
            }
        }

        if isa_and_present<GenericParamType>(param) {
            var *g = cast<GenericParamType>(unwrap!(param))
            // Generic code reads and writes its T as a plain value, so no T is
            // ever deduced atomic, nor an array of atomics (`fn <T> f(p: *T)`
            // against a `*atomic i64`).
            if g->owner == &null || holds_atomic(arg) {
                return ImplicitRank::None
            }

            return if (self.bind(g->owner, g->param_index, arg)) => (ImplicitRank::Exact)
                   else => ImplicitRank::None
        }

        if !unwrap!(param)->is_dependent() {
            // Concrete parameter: the ordinary relation.
            if param == arg {
                return ImplicitRank::Exact
            }

            if !top {
                return ImplicitRank::None
            }

            return unwrap!(self.conv)->implicit(arg, param)
        }

        // P = cv T': A must carry every qualifier P does, and T' deduces
        // from A minus them. `const T&` against `const int` is T := int;
        // `const T*` against `const volatile int*` is T := volatile int.
        if isa_and_present<QualifiedType>(param) {
            var pq = cast<QualifiedType>(unwrap!(param))->quals
            var aq = canon_quals(arg)
            if (aq & pq) != pq {
                return ImplicitRank::None
            }

            var *rest? = self.sc->types->qualified(canon_unqual(arg), (aq & ~pq))
            return self.unify(cast<QualifiedType>(unwrap!(param))->inner, rest, false)
        }

        // A dependent C++ reference parameter (only imported signatures have
        // one): deduction looks THROUGH it: [temp.deduct.call]/3, "if P is
        // a reference type, the type referred to by P is used", so
        // `push(const T&)` with an i32 deduces T := i32. Binding then ranks
        // as Conversion::_bind_ref does: lvalue refs as the referee's match,
        // rvalue refs never better than Converted, since no value category
        // is known here. A caller that knows the argument's reads the
        // referee's own match from rref_rank. Concrete refs never reach
        // here; the branch above sends them through Conversion.
        if isa_and_present<CXXLValueRefType>(param) || isa_and_present<CXXRValueRefType>(param) {
            var *a? = arg
            if isa_and_present<CXXLValueRefType>(a) {
                a = cast<CXXLValueRefType>(unwrap!(a))->referee
            }

            if isa_and_present<CXXRValueRefType>(a) {
                a = cast<CXXRValueRefType>(unwrap!(a))->referee
            }

            if isa_and_present<CXXLValueRefType>(param) {
                return self._unify_referee(
                    cast<CXXLValueRefType>(unwrap!(param))->referee,
                    a,
                )
            }

            var rr = self._unify_referee(
                cast<CXXRValueRefType>(unwrap!(param))->referee,
                a,
            )

            self.rref_rank = rr
            return if (rr != ImplicitRank::None) => (ImplicitRank::Converted)
                   else => ImplicitRank::None
        }

        // A computed value argument (`Buf<N + 1>`, Compiler/Spec/Eval.md#value-nodes) is a
        // non-deduced context: it binds nothing; the substituted type is
        // compared after deduction.
        if isa_and_present<TypeExpr>(param) && cast<TypeExpr>(unwrap!(param))->is_value {
            return ImplicitRank::Exact
        }

        // An associated type of a parameter (`I::Item` in `f: fn(I::Item) ->
        // U`) is a non-deduced context ([temp.deduct.type]/5.1): it binds
        // nothing. Once what it names is bound (an extension's parameter by
        // the receiver, a parameter by an earlier argument) it is that type
        // and has to match; until then the argument is checked against the
        // substituted parameter after deduction.
        // A lane query (`__builtin_simd_mask<V>`) is one too: many lane types share
        // a mask, so V is read from another argument and the query compared after.
        if (isa_and_present<AssocType>(param) && !isa_and_present<AssocType>(arg))
            || (isa_and_present<LaneQueryType>(param) && !isa_and_present<LaneQueryType>(arg)) {
            var *sub? = self.substitute(param)
            if sub == &null || sub->is_dependent() {
                return ImplicitRank::Exact
            }

            var *sc? = canon_unqual(
                if (sub->canonical != &null) => (sub->canonical) else => sub,
            )

            if sc == canon_unqual(arg) {
                return ImplicitRank::Exact
            }

            return if (top && self.conv != &null) => (self.conv->implicit(
                       arg,
                       sc,
                   ))
                   else => ImplicitRank::None
        }

        // Dependent composite: same shape, recurse exact.
        if unwrap!(param)->kind != unwrap!(arg)->kind {
            // *Derived -> *Base<T>: allow the top-level pointer case through
            // the base's own record when the shapes are both pointers.
            return ImplicitRank::None
        }

        match unwrap!(param)->kind {
            case TypeKind::PointerType {
                if self.tu.is_unsafe_ptr(param) != self.tu.is_unsafe_ptr(arg) {
                    return ImplicitRank::None
                }

                // A qualification conversion at the outermost pointer
                // ([temp.deduct.call]/4): `*const T` takes a `*i64`, T := i64,
                // as the concrete `*i64 -> *const i64` already converts. Only
                // here: deeper levels must match, or `**const T` would accept
                // a `**T` C++ refuses.
                var *ppe = cast<PointerType>(unwrap!(param))->pointee
                var *ape = cast<PointerType>(unwrap!(arg))->pointee
                if top && isa<QualifiedType>(ppe) {
                    return self._unify_adding_quals(
                        cast<QualifiedType>(ppe),
                        ape,
                    )
                }

                return self._inner(self.unify(ppe, ape, false))
            } case TypeKind::NullableType {
                return self._inner(
                    self.unify(
                        cast<NullableType>(unwrap!(param))->inner,
                        cast<NullableType>(unwrap!(arg))->inner,
                        false,
                    ),
                )
            } case TypeKind::VectorType {
                return self._inner(
                    self.unify(
                        cast<VectorType>(unwrap!(param))->element,
                        cast<VectorType>(unwrap!(arg))->element,
                        false,
                    ),
                )
            } case TypeKind::SetType {
                return self._inner(
                    self.unify(
                        cast<SetType>(unwrap!(param))->element,
                        cast<SetType>(unwrap!(arg))->element,
                        false,
                    ),
                )
            } case TypeKind::FixedArrayType {
                var *pa = cast<FixedArrayType>(unwrap!(param))
                var *aa = cast<FixedArrayType>(unwrap!(arg))
                // A runtime array binds only to a runtime-array parameter,
                // which takes a fixed array too; no length is deduced.
                if aa->runtime_extent && !pa->runtime_extent {
                    return ImplicitRank::None
                }

                if pa->runtime_extent {
                    return self._inner(
                        self.unify(pa->element, aa->element, false),
                    )
                }

                // `[T; N]` against `[i32; 3]` deduces the value parameter
                // N := 3 (Compiler/Spec/Eval.md#generic-value-parameters). In a
                // generic body against `[i32; K]` it is N := K, K itself
                // the instance's, as `f<K>(a)` would write it.
                var *pn? = dyn_cast_if_present<GenericParamType>(
                    pa->extent_param,
                )

                if pa->extent_param != &null && (aa->extent_param == &null || pn != &null) {
                    // A computed extent (`[T; N + 1]`) is a non-deduced
                    // context, as in C++: it binds nothing here; N comes
                    // from another argument, and the substituted parameter
                    // type is checked against this one after (Compiler/Spec/Eval.md#value-nodes).
                    if isa_and_present<TypeExpr>(pa->extent_param) {
                        return self._inner(
                            self.unify(pa->element, aa->element, false),
                        )
                    }

                    if pn == &null || pn->owner == &null {
                        return ImplicitRank::None
                    }

                    var *v? = aa->extent_param
                    if v == &null {
                        v = self.sc->types->value_arg(
                            false,
                            aa->size_bits as u64,
                        )
                    }

                    if !self.bind(pn->owner, pn->param_index, v) {
                        return ImplicitRank::None
                    }

                    return self._inner(
                        self.unify(pa->element, aa->element, false),
                    )
                }

                if pa->extent_param != aa->extent_param || pa->size_bits != aa->size_bits {
                    return ImplicitRank::None
                }

                return self._inner(self.unify(pa->element, aa->element, false))
            } case TypeKind::MapType {
                var *pm = cast<MapType>(unwrap!(param))
                var *am = cast<MapType>(unwrap!(arg))
                if self.unify(pm->key, am->key, false) == ImplicitRank::None {
                    return ImplicitRank::None
                }

                return self._inner(self.unify(pm->value, am->value, false))
            } case TypeKind::FunctionPointerType {
                var *pf = cast<FunctionPointerType>(unwrap!(param))
                var *af = cast<FunctionPointerType>(unwrap!(arg))
                if pf->params.size() != af->params.size() {
                    return ImplicitRank::None
                }

                // A `fn` value never narrows to a raw `unsafe fn` (Conversion).
                if pf->is_raw && !af->is_raw {
                    return ImplicitRank::None
                }

                if pf->call_conv != af->call_conv {
                    return ImplicitRank::None
                }

                // As C++ deduces ([temp.deduct.call]/4): the argument itself
                // may be `noexcept` where P is not, which ranks as the
                // conversion it is at a concrete P (Conversion::implicit); a
                // type inside another is the same type.
                var sheds = af->is_noexcept && !pf->is_noexcept
                if pf->is_raw && pf->is_noexcept != af->is_noexcept && (pf->is_noexcept || !top) {
                    return ImplicitRank::None
                }

                for var i: usize = 0; i < pf->params.size(); ++i {
                    if self.unify(pf->params[i], af->params[i], false) == ImplicitRank::None {
                        return ImplicitRank::None
                    }
                }

                if pf->return_type == &null != (af->return_type == &null) {
                    return ImplicitRank::None
                }

                var r = if (pf->return_type == &null) => (ImplicitRank::Exact)
                        else => self.unify(
                            pf->return_type,
                            af->return_type,
                            false,
                        )

                return if (sheds && r != ImplicitRank::None) => (ImplicitRank::Converted)
                       else => self._inner(r)
            } case TypeKind::RecordType {
                var *pr = cast<RecordType>(unwrap!(param))
                var *ar = cast<RecordType>(unwrap!(arg))
                // `Foo<T>` against `Foo<i32>`: the arg's decl is an instance of
                // the param's pattern (or the pattern itself for a dependent arg).
                var *ppat? = NameLookup::representative(
                    self.tu.pattern_of(pr->decl),
                )

                var *apat? = NameLookup::representative(
                    self.tu.pattern_of(ar->decl),
                )

                if ppat != apat {
                    return ImplicitRank::None
                }

                // `L<T>::P` against `L<i32>::P`: the enclosing instances
                // unify too (RecordType::outer), so T := i32.
                if pr->outer != &null || ar->outer != &null {
                    if pr->outer == &null || ar->outer == &null {
                        return ImplicitRank::None
                    }

                    if self.unify(pr->outer, ar->outer, false) == ImplicitRank::None {
                        return ImplicitRank::None
                    }
                }

                for var i: usize = 0; i < pr->args.size(); ++i {
                    // `Outcome<i32, E...>` against `Outcome<i32, f64, bool>`:
                    // a trailing pack takes every argument from here on, and
                    // one already deduced must be those exactly.
                    var *pg? = dyn_cast<GenericParamType>(pr->args[i])
                    if pg != &null
                        && pg->is_pack
                        && i + 1 == pr->args.size()
                        && pg->owner != &null {
                        if i > ar->args.size() {
                            return ImplicitRank::None
                        }

                        var have: [*Type]
                        if self.pack_elems(pg->owner, pg->param_index, &have) {
                            if have.size() != ar->args.size() - i {
                                return ImplicitRank::None
                            }

                            for var k: usize = 0; k < have.size(); ++k {
                                if have[k] != ar->args[i + k] {
                                    return ImplicitRank::None
                                }
                            }

                            return ImplicitRank::Exact
                        }

                        self.open_pack(pg->owner, pg->param_index)
                        for var k: usize = i; k < ar->args.size(); ++k {
                            self.push_pack(
                                pg->owner,
                                pg->param_index,
                                ar->args[k],
                            )
                        }

                        return ImplicitRank::Exact
                    }

                    if i >= ar->args.size() {
                        return ImplicitRank::None
                    }

                    // An imported default's stand-in (`_Allocator` in
                    // `vector<T, _Allocator>`) is the primary's own
                    // parameter, one for every mention of the primary, so
                    // binding it binds one parameter to two allocators in
                    // `vector<vector<T>>` and `(vector<T>, vector<U>)` and
                    // conflicts. Not deduced from: substituting the
                    // parameter fills the default over the deduced
                    // arguments, and that is checked against the argument.
                    if self.cxx_default_slot(pr, i) != &null {
                        continue
                    }

                    if self.unify(pr->args[i], ar->args[i], false) == ImplicitRank::None {
                        return ImplicitRank::None
                    }
                }

                if pr->args.size() != ar->args.size() {
                    return ImplicitRank::None
                }

                return ImplicitRank::Exact
            } case TypeKind::AssocType {
                // `T::Map<K>` against `T::Map<i32>`: one associated type of
                // one head, so its arguments unify as a record's do (K :=
                // i32). The head and the interface are matched, not deduced
                // from: both are the caller's own already.
                var *pa = cast<AssocType>(unwrap!(param))
                var *aa = cast<AssocType>(unwrap!(arg))
                if NameLookup::representative(pa->assoc) != NameLookup::representative(
                    aa->assoc,
                ) {
                    return ImplicitRank::None
                }

                if pa->args.size() != aa->args.size() {
                    return ImplicitRank::None
                }

                if self.unify(pa->base, aa->base, false) == ImplicitRank::None {
                    return ImplicitRank::None
                }

                if self.unify(pa->iface, aa->iface, false) == ImplicitRank::None {
                    return ImplicitRank::None
                }

                for var i: usize = 0; i < pa->args.size(); ++i {
                    if self.unify(pa->args[i], aa->args[i], false) == ImplicitRank::None {
                        return ImplicitRank::None
                    }
                }

                return ImplicitRank::Exact
            } case TypeKind::LaneQueryType {
                // `__builtin_simd_mask<V>` against `__builtin_simd_mask<W>` in a
                // generic body: the same query of the bases, V := W.
                var *pq = cast<LaneQueryType>(unwrap!(param))
                var *aq = cast<LaneQueryType>(unwrap!(arg))
                if pq->is_mask != aq->is_mask {
                    return ImplicitRank::None
                }

                return if (self.unify(
                           pq->base,
                           aq->base,
                           false,
                       ) != ImplicitRank::None) => (ImplicitRank::Exact)
                       else => ImplicitRank::None
            } default {
                return ImplicitRank::None
            }
        }
    }

    /// A reference parameter's referee against the argument's value type
    /// ([temp.deduct.call]/3). The argument's cv is NOT stripped here: it
    /// is the referee's, not a top-level cv, so `T&` against a `const i32`
    /// is T := const i32, the only way it binds. The referee's own cv is
    /// matched off first, and binding may ADD it: `const T&` against a
    /// `const i32` or an `i32` is T := i32 either way.
    priv fn _unify_referee(self, referee: *Type?, a: *Type?) -> ImplicitRank {
        if referee == &null || a == &null {
            return ImplicitRank::None
        }

        var *p?    = referee
        var *rest? = a
        if isa<QualifiedType>(referee) {
            var pq = cast<QualifiedType>(referee)->quals
            var aq = canon_quals(a)
            rest = self.sc->types->qualified(canon_unqual(a), (aq & ~pq))
            p    = cast<QualifiedType>(referee)->inner
        }

        var mark = self.bindings.size()
        var r    = self.unify(p, rest, false)
        if r != ImplicitRank::None {
            return r
        }

        return self._unify_from_base(p, rest, mark)
    }

    /// [temp.deduct.call]/4.3: P a class template-id, A a class DERIVED from
    /// an instance of it: deduce from that base. `getline(basic_istream<C,
    /// T>&, basic_string<C, T, A>&)` with an ifstream binds C and T from its
    /// `basic_istream<char, ...>` base; matched only against the arg's own
    /// record, every stream argument was SC063E. The first base that unifies
    /// wins, and the binding ranks as a conversion (derived-to-base).
    /// `mark`: the bindings to roll back to before each attempt.
    priv fn _unify_from_base(self, p: *Type?, a: *Type?, mark: usize) -> ImplicitRank {
        var *pc? = canon_unqual(p)
        var *ac? = canon_unqual(a)
        if pc == &null || ac == &null || (!isa<RecordType>(pc)) || !isa<RecordType>(ac) {
            return ImplicitRank::None
        }

        var *ppat? = NameLookup::representative(
            self.tu.pattern_of(cast<RecordType>(pc)->decl),
        )

        var bases: [*Type]
        self.base_records(ac, &bases)
        for var i: usize = 0; i < bases.size(); ++i {
            var *b = cast<RecordType>(bases[i])
            if NameLookup::representative(self.tu.pattern_of(b->decl)) != ppat {
                continue
            }

            while self.bindings.size() > mark {
                self.bindings.pop()
            }

            if self.unify(pc, bases[i], false) != ImplicitRank::None {
                return ImplicitRank::Converted
            }
        }

        while self.bindings.size() > mark {
            self.bindings.pop()
        }

        return ImplicitRank::None
    }

    /// `cv T'` against `ae` where `ae` may lack some of the qualifiers:
    /// T' deduces from `ae` minus the ones it has, and a qualifier `ae`
    /// lacks is added by the conversion, so the match is Converted. The
    /// outermost level of a pointer or a slice only ([temp.deduct.call]/4):
    /// deeper levels must match, or `**const T` would accept a `**T`.
    priv fn _unify_adding_quals(self, pe: *QualifiedType, ae: *Type?) -> ImplicitRank {
        if canon_has_atomic(pe) != canon_has_atomic(ae) { // never added: quals_fit
            return ImplicitRank::None
        }

        var pq     = pe->quals
        var aq     = canon_quals(ae)
        var *rest? = self.sc->types->qualified(canon_unqual(ae), (aq & ~pq))
        var r      = self._inner(self.unify(pe->inner, rest, false))
        if r == ImplicitRank::None {
            return r
        }

        return if ((aq & pq) == pq) => (r) else => ImplicitRank::Converted
    }

    /// A by-value argument seen as the generic slice parameter `param`
    /// through the view Conversion gives it: an array as its slice
    /// (TypeUtil::array_view, a const array as `[const E;]`), and a slice or
    /// a vector of E as the `[E;]` or `[const E;]` it converts to
    /// (Conversion::implicit, the vector's `@implicit op as` included).
    /// The array stands for the slice of its elements, as C++ deduces from
    /// the pointer an array decays to ([temp.deduct.call]/2), and T deduces
    /// from the view's element, which may add const the way a pointer's
    /// outermost level does. `arg` is read through a C++ reference, the
    /// referee's const kept. A const view element reaches only `[const
    /// T;]`: T never deduces to a const type through a view, or a body
    /// assigning through T fails in the backend instead of here. Always
    /// Converted: an exact `[T; N]` overload wins. Called only where the
    /// argument passes by value: an `@inout` parameter binds the argument
    /// itself, and a view is no lvalue of the parameter's type.
    fn unify_view(self, param: *Type?, arg: *Type?) -> ImplicitRank {
        var *pr? = dyn_cast_if_present<RecordType>(canon_unqual(param))
        if pr == &null || !self.tu.is_slice(pr) || pr->args.size() != 1 {
            return ImplicitRank::None
        }

        var *ref?  = peel_ref(arg)
        var *view? = self.tu.array_view(ref)
        if view == &null
            && self.conv != &null
            && (self.tu.is_slice(ref) || self.tu.is_vector_like(ref)) {
            var have = self.tu.record_args(ref)
            if have.size() == 1 {
                // whichever view a concrete `[E;]` / `[const E;]` parameter
                // would take: the two-word Vector's comes from its own
                // `@implicit op as`, and a const vector has only the const
                // one. mutable view first so `[T;]` deduces from it too
                var *conv = unwrap!(self.conv)
                var *mv?  = self.tu.slice_of(have[0])
                var *cv? = self.tu.slice_of(
                    self.sc->types->qualified(have[0], QUAL_CONST),
                )

                if conv->implicit(ref, mv) != ImplicitRank::None {
                    view = mv
                } else if conv->implicit(ref, cv) != ImplicitRank::None {
                    view = cv
                }
            }
        }

        var *ar? = dyn_cast_if_present<RecordType>(canon_unqual(view))
        if ar == &null || ar->args.size() != 1 {
            return ImplicitRank::None
        }

        var *pe = pr->args[0]
        var *ve = ar->args[0]
        var r   = ImplicitRank::None
        if isa<QualifiedType>(pe) {
            r = self._unify_adding_quals(cast<QualifiedType>(pe), ve)
        } else if !canon_has_const(ve) {
            r = self.unify(pe, ve, false)
        }

        return if (r == ImplicitRank::None) => (r) else => ImplicitRank::Converted
    }

    priv fn _inner(self, r: ImplicitRank) -> ImplicitRank {
        return if (r == ImplicitRank::None) => (ImplicitRank::None) else => ImplicitRank::Exact
    }

    /// # Self through a bound

    /// An interface's members are declared against the INTERFACE's own `Self`.
    /// For example, `fn combine(const self, other: Self) -> Self` canonicalizes to
    /// `record(I)` in both positions. Reached through a bound `T impl I`,
    /// every one of those `record(I)` is really the parameter: the method is
    /// being called on a `T`, so what it takes and returns is a `T`.
    ///
    /// A structural rewrite through the store, and nothing else in `t`
    /// changes. Deliberately NOT folded into substitute(): that one maps
    /// generic params to deduced arguments and is driven by `is_dependent`,
    /// while `record(I)` for a non-generic I is not dependent at all. Two
    /// different substitutions, two functions.
    ///
    /// Only a BARE `record(I)` is the receiver. `I<X>` names a different
    /// entity and its arguments are rewritten in place instead.
    /// `t`, a parameter or return type of member `f`, as the call site
    /// sees it, given the value `receiver` it was reached through. THE home
    /// of the Self rule: overload resolution needs it to judge viability
    /// (`fn merge(self, other: Self)` reached through a `T impl Drawable`
    /// takes a T, and ranking the argument against `Drawable` would reject
    /// the call outright) and CallTyping needs it again on the winner, so
    /// neither owns it.
    ///
    /// A no-op unless `f` is declared in an interface: `Self` in a class body
    /// already means that class, and the receiver IS that class.
    fn through_receiver(self, f: *FunctionDecl?, receiver: *Type?, t: *Type?) -> *Type? {
        if t == &null || receiver == &null || f == &null {
            return t
        }

        if f->semantic_dc == &null {
            return t
        }

        var *home? = (unwrap!(f->semantic_dc))->owner_decl()
        if home == &null || !isa<InterfaceDecl>(home) {
            return t
        }

        return self.replace_self(t, home, receiver, true)
    }

    // replace_self / own_args: Substitution's (the base class), since an
    // associated type's default is read with Self := the conformer there.

    /// The instance of requirement `f`'s DECLARING interface that a
    /// qualified call names through interface instance `q`: `Sub<i32>::get`,
    /// with `interface <T> Sub derives Container<T>`, calls Container<i32>'s
    /// `get`. The composed list says which instance a requirement came
    /// through (Requirement::source), over q's interface's parameters. Null
    /// when `f` is no requirement of q's interface.
    fn declaring_instance(self, f: *FunctionDecl?, q: *Type?) -> *Type? {
        if f == &null || q == &null || f->semantic_dc == &null {
            return &null
        }

        var *qr? = canon_unqual(q)
        var *qd? = self.tu.record_decl(qr)
        if qd == &null {
            return &null
        }

        var qi: *InterfaceDecl? = dyn_cast_if_present<InterfaceDecl>(
            NameLookup::representative(self.tu.pattern_of(qd)),
        )

        if qi == &null {
            return &null
        }

        var *home? = NameLookup::representative(
            (unwrap!(f->semantic_dc))->owner_decl(),
        )

        if home == unwrap!(qi) {
            return qr
        }

        var *fr? = NameLookup::representative(f)
        for var i: usize = 0; i < qi->requirements.size(); ++i {
            var *r = qi->requirements.get(i)
            if NameLookup::representative(r->decl) != fr || is_null_addr(r->source) {
                continue
            }

            var *src? = canon_unqual(
                if (r->source->canonical != &null) => (r->source->canonical) else => r->source,
            )

            if !unwrap!(src)->is_dependent() {
                return src
            }

            var d = Deduction(self.sc, self.conv)
            d.bind_from_record(qr)
            var *s? = d.substitute(src)
            return if (s != &null) => (canon_unqual(s)) else => &null
        }

        return &null
    }
}
