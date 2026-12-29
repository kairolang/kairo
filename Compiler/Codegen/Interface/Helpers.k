/// --- The Kairo Project ------------------ Codegen/Interface/Helpers.k --- ///
///
///   InterfaceEmitter, part: helper blocks. The runtime C++ a TU defines
///   once, ahead of the declarations that use it, each behind a HelperBlock
///   bit: the panic API and its sets, raw slots, union-storage locals,
///   forwarding, the no-panic wrappers, niche traits and pack unions.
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

import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts
import AST::EnumNiche::{
    enum_has_niche_trait,
    niche_bool_count,
}
import AST::LangItems::{
    LangMembers,
    LowerTargets,
    PreambleHelper,
    WellKnownType,
}
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_info,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations
import AST::OperatorFacts::OperatorFacts
import Codegen::CodegenContext::{
    LINE_KEYED,
    LINE_OBJECT,
}
import Codegen::Interface::Enums
import Codegen::Interface::InterfaceEmitter::{
    HelperBlock,
    InterfaceEmitter,
}
import Codegen::Interface::Records
import Codegen::Plan::EmitPlan::{
    ExtScope,
    PlanMode,
    PlanTier,
}
import Codegen::Spell::Spell
import Config::Target::ObjectFormat
import Sema::Type::PanicSets::panic_fnv64
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend InterfaceEmitter {
    /// A deferred value and its one use (LowerTargets::later). Each step from
    /// the closure's `return` to the object is an elided prvalue, so the
    /// value is built where it is kept and needs no copy or move. A class of
    /// its own, not the bare closure: what takes a value tells the two apart
    /// by it. Plain C++17, as every header's helpers.
    ///
    /// Once per unit, for a memberwise constructor and the zero-sized
    /// members, which both take one; guarded in a header, as _unit_block.
    prot fn _later_block(self) {
        if self.written.has(HelperBlock::Later) {
            return
        }

        var header = self._plan->mode() == PlanMode::Header
        if header {
            self._cg->out()->directive(
                self._tu_at(),
                "#ifndef " + LowerTargets::later_guard(),
            )

            self._cg->out()->directive(
                self._tu_at(),
                "#define " + LowerTargets::later_guard(),
            )
        }

        var lt = LowerTargets::later()
        var nw = LowerTargets::later_now()
        var ft = LowerTargets::later_fits()
        var t = "template <class F> struct " + lt + " { F f; constexpr explicit " + lt + "(F g) noexcept : f(static_cast<F&&>(g)) {} }; "
        t += "template <class T> constexpr T&& " + nw + "(T&& v) noexcept { return static_cast<T&&>(v); } "
        t += "template <class F> constexpr auto " + nw + "(" + lt + "<F>&& l) -> decltype(l.f()) { return l.f(); } "
        t += "template <class Z, class A> inline constexpr bool " + ft + " = __is_constructible(Z, A); "
        t += "template <class Z, class F> inline constexpr bool " + ft + "<Z, " + lt + "<F>> = __is_same(__remove_cv(decltype(static_cast<F*>(nullptr)->operator()())), __remove_cv(Z));"
        self._cg->out()->spell(self._tu_at(), t)
        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(self._tu_at(), "#endif")
        }

        self._named_block(header)
        self.written.set(HelperBlock::Later)
    }

    /// The values a generic body writes for named slots: each a base whose
    /// type has the slot, so the pointer conversion finds it, and one that is
    /// not there leaves the `void` overload. `__kairo_named_part` is what
    /// one gives an aggregate's part: a member that holds a zero-sized object
    /// takes a deferred value itself and evaluates it at its address, and so
    /// does an array of them for each of its elements. One value may stand for
    /// all the slots of an array field, at the first of them: `__kairo_named_way`
    /// says which kind it is, once per field. Under a guard of its
    /// own: a header written before these were has only the block above.
    priv fn _named_block(self, header: bool) {
        if header {
            self._cg->out()->directive(
                self._tu_at(),
                "#ifndef " + LowerTargets::named_guard(),
            )

            self._cg->out()->directive(
                self._tu_at(),
                "#define " + LowerTargets::named_guard(),
            )
        }

        var sz = LowerTargets::cxx_size_t()
        var nd = LowerTargets::memberwise_named()
        var fs = LowerTargets::memberwise_fields()
        var va = LowerTargets::memberwise_value()
        var sl = LowerTargets::memberwise_slot()
        var t  = "template <" + sz + "...> struct " + fs + " {}; "
        t += "template <" + sz + " K, class V> struct " + va + " { V&& v; }; "
        t += "template <class...> struct " + nd + "; "
        t += "template <" + sz + "... I, class... V> struct " + nd + "<" + fs + "<I...>, V...> : " + va + "<I, V>... { constexpr explicit " + nd + "(" + fs + "<I...>, V&&... v) noexcept : " + va + "<I, V>{static_cast<V&&>(v)}... {} }; "
        t += "template <" + sz + "... I, class... V> " + nd + "(" + fs + "<I...>, V&&...) -> " + nd + "<" + fs + "<I...>, V...>; "
        t += "template <" + sz + " K, class D, class V> constexpr V&& " + sl + "(const " + va + "<K, V>* p) noexcept { return static_cast<V&&>(p->v); } "
        t += "template <" + sz + " K, class D> constexpr D " + sl + "(const void*) noexcept { return D{}; } "
        var tb = LowerTargets::memberwise_table()
        var ea = LowerTargets::memberwise_each()
        var em = LowerTargets::memberwise_elem()
        t += "template <class F> struct " + tb + " { F f; }; template <class F> " + tb + "(F) -> " + tb + "<F>; "
        t += "template <class V, " + sz + " N> struct " + ea + " { V v[N]; }; "
        t += "template <class F> struct __kairo_named_cell { F f; " + sz + " i; template <class B> constexpr B get() noexcept { return f(static_cast<B*>(nullptr), i); } }; "
        t += "template <class V> constexpr int __kairo_named_kind = 0; template <class F> constexpr int __kairo_named_kind<" + tb + "<F>> = 1; template <class V, " + sz + " N> constexpr int __kairo_named_kind<" + ea + "<V, N>> = 2; "
        t += "template <" + sz + " B, class S> constexpr int __kairo_named_way = ::__kairo_named_kind<__remove_cvref(decltype(::" + sl + "<B, void*>(static_cast<const S*>(nullptr))))>; "
        t += "template <class F> constexpr __kairo_named_cell<F> __kairo_named_cell_of(const " + tb + "<F>& t, " + sz + " i) noexcept { return {t.f, i}; } "
        t += "template <" + sz + " B, " + sz + " K, class D, class S> constexpr decltype(auto) " + em + "(const S* s, " + sz + " i) noexcept { if constexpr (::__kairo_named_way<B, S> == 1) { return ::__kairo_named_cell_of(::" + sl + "<B, D>(s), i); } else if constexpr (::__kairo_named_way<B, S> == 2) { auto&& e = ::" + sl + "<B, D>(s); return static_cast<__remove_reference_t(decltype(e.v[i]))&&>(e.v[i]); } else { return ::" + sl + "<K, D>(s); } } "
        t += "template <class T, T... I> struct " + LowerTargets::memberwise_seq() + " {}; "
        t += InterfaceEmitter::_fits_text()
        var zf = LowerTargets::zst_field()
        var za = LowerTargets::zst_array_class()
        var pt = LowerTargets::memberwise_part()
        var by = "::" + sl + "<K, void>("
        t += "template <class Z, int I, class O> struct " + zf + "; template <class Z, " + sz + " N> struct " + za + "; "
        t += "template <" + sz + " K, class D, class S> struct " + pt + " { using type = D; static constexpr decltype(auto) of(const S* s, " + sz + " i = 0) { return ::" + LowerTargets::later_now() + "(::" + LowerTargets::memberwise_to() + "<D>(::" + em + "<K, K, void>(s, i))); } }; "
        t += "template <" + sz + " K, class D, " + sz + " N, class S> struct " + pt + "<K, D[N], S> : " + pt + "<K, D, S> {}; "
        t += "template <" + sz + " K, class Z, int I, class O, class S> struct " + pt + "<K, " + zf + "<Z, I, O>, S> { using type = " + zf + "<Z, I, O>; static constexpr decltype(auto) of(const S* s) { return " + by + "s); } }; "
        var each = "{ using type = decltype(" + by + "static_cast<const S*>(nullptr))); static constexpr decltype(auto) of(const S* s) { return " + by + "s); } }; "
        t += "template <" + sz + " K, class Z, " + sz + " N, class S> struct " + pt + "<K, " + za + "<Z, N>, S> " + each.copy()
        t += "template <" + sz + " K, class Z, " + sz + " N, int I, class O, class S> struct " + pt + "<K, " + zf + "<" + za + "<Z, N>, I, O>, S> " + each
        self._cg->out()->spell(self._tu_at(), t)
        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(self._tu_at(), "#endif")
        }
    }

    /// Which number a field of type D has room for. A generic body gives its
    /// value to whichever declaration serves the instance, whose field may be
    /// narrower than the one the value was checked against, and the cast that
    /// builds an aggregate's part would drop digits without a word. A value is
    /// judged by its type: the field's holds every value of it. A number with
    /// marks (LowerTargets::memberwise_as) is judged by each of them, so a
    /// literal fits wherever its value does. A `?` field is judged by what it
    /// holds, and a class or a union takes what its constructors take unasked:
    /// none of the explicit ones.
    ///
    /// A constant is worked out in the type of the field that takes it, as in
    /// braces on a concrete type: its marks are those of its literals, each of
    /// which that type has to hold (a float rounds one, and an integer type
    /// wraps the result), and of the operators it has to have.
    priv static fn _fits_text() -> string {
        var sz  = LowerTargets::cxx_size_t()
        var lt  = LowerTargets::later()
        var nw  = LowerTargets::later_now()
        var to  = LowerTargets::memberwise_to()
        var li  = LowerTargets::memberwise_int()
        var fr  = LowerTargets::memberwise_frac()
        var as_ = LowerTargets::memberwise_as()
        var ol  = LowerTargets::memberwise_only()
        var ch  = LowerTargets::memberwise_choice()
        var co  = LowerTargets::memberwise_const()
        var at_ = LowerTargets::memberwise_frac_at()
        var op_ = LowerTargets::memberwise_op()
        var t   = ""
        t += "namespace builtin { template <class T> struct Null; } "
        t += "template <class T> struct __kairo_named_bare { using type = T; }; "
        t += "template <class T, class> struct " + LowerTargets::memberwise_at_choice() + " { using type = T; }; "
        t += "template <class T> struct __kairo_named_bare<const T> : __kairo_named_bare<T> {}; "
        t += "template <class T> struct __kairo_named_bare<::builtin::Null<T>> : __kairo_named_bare<T> {}; "
        t += "template <class T> constexpr bool __kairo_named_class = __is_class(T) || __is_union(T); "
        // a type to work a constant out in: f256 is a class that is. A C++ class
        // that converts to int adds as int, and is none
        t += "template <class T> constexpr bool __kairo_named_math = __is_arithmetic(T) || requires (T a) { requires __is_same(decltype(-a), T); requires __is_same(decltype(a + a), T); requires __is_same(decltype(a - a), T); requires __is_same(decltype(a * a), T); requires __is_same(decltype(a / a), T); }; "
        t += "template <class D, class T, bool = ::__kairo_named_math<D>> struct __kairo_named_in { using type = D; }; template <class D, class T> struct __kairo_named_in<D, T, false> { using type = T; }; "
        t += "template <class J> struct " + ch + " { int i; J v; }; "
        t += "template <class P, class F> struct " + co + " { P p; F f; }; template <class P, class F> " + co + "(P, F) -> " + co + "<P, F>; "
        t += "template <class V, class... L> struct __kairo_named_number { V v; using type = __remove_cvref(decltype(::" + nw + "(static_cast<V&& (*)()>(nullptr)()))); template <class B> constexpr B get() noexcept { if constexpr (::__kairo_named_class<B>) { return ::" + nw + "(static_cast<V&&>(v)); } else { return static_cast<B>(::" + nw + "(static_cast<V&&>(v))); } } }; "
        t += "template <class P, class F, class... L> struct __kairo_named_number<" + co + "<P, F>, L...> { " + co + "<P, F> v; using way = __remove_cvref(decltype(::" + nw + "(static_cast<P&& (*)()>(nullptr)()))); using type = decltype(way::v); template <class B> constexpr B get() noexcept { way p = ::" + nw + "(static_cast<P&&>(v.p)); if constexpr (::__kairo_named_class<B>) { if (p.i == 0) { return p.v; } return v.f(static_cast<typename __kairo_named_in<B, type>::type*>(nullptr), p.i); } else if constexpr (__is_constructible(B, type)) { return p.i == 0 ? static_cast<B>(p.v) : v.f(static_cast<B*>(nullptr), p.i); } else { return p.i == 0 ? static_cast<B>(static_cast<float>(p.v)) : v.f(static_cast<B*>(nullptr), p.i); } } }; "
        t += "template <class... L, class V> constexpr __kairo_named_number<V, L...> " + as_ + "(V&& v) noexcept { return {static_cast<V&&>(v)}; } "
        t += "template <bool N, unsigned long long H, unsigned long long M> struct " + li + " {}; "
        t += "template <" + sz + " S, int X> struct " + fr + " {}; template <bool I, int C = 0> struct " + ol + " {}; "
        t += "template <class T, class Q = long double> constexpr T " + at_ + "(double d, float f, long double l, const char* s, " + sz + " n, Q q = 0) noexcept { if constexpr (requires { T::lit_(s, n); }) { return T::lit_(s, n); } else if constexpr (__is_same(T, float)) { return f; } else if constexpr (sizeof(T) <= 8 || ::__kairo_named_class<T>) { return static_cast<T>(d); } else if constexpr (__is_same(T, Q)) { return q; } else { return static_cast<T>(l); } } "
        t += "template <class T, bool = (sizeof(T) <= 8)> struct __kairo_named_wrap { using type = unsigned long long; }; template <class T> struct __kairo_named_wrap<T, false> { using type = __make_unsigned(T); }; "
        t += "template <class T, int K> constexpr T " + op_ + "(T a, T b) noexcept { using U = typename __kairo_named_wrap<T>::type; if constexpr (K == 0) { return static_cast<T>(static_cast<U>(a) + static_cast<U>(b)); } else if constexpr (K == 1) { return static_cast<T>(static_cast<U>(a) - static_cast<U>(b)); } else if constexpr (K == 2) { return static_cast<T>(static_cast<U>(a) * static_cast<U>(b)); } else if constexpr (K == 3 || K == 4) { if constexpr (__is_signed(T)) { if (b == static_cast<T>(-1)) { return K == 3 ? static_cast<T>(static_cast<U>(0) - static_cast<U>(a)) : static_cast<T>(0); } } return static_cast<T>(K == 3 ? a / b : a % b); } else if constexpr (K == 5) { return static_cast<T>(a & b); } else if constexpr (K == 6) { return static_cast<T>(a | b); } else if constexpr (K == 7) { return static_cast<T>(a ^ b); } else if constexpr (K == 8) { return static_cast<T>(static_cast<U>(0) - static_cast<U>(a)); } else if constexpr (K == 9) { return static_cast<T>(~static_cast<U>(a)); } else if constexpr (K == 10) { return static_cast<T>(static_cast<U>(a) << b); } else { return static_cast<T>(a >> b); } } "
        t += "template <class D, class V> constexpr bool __kairo_named_holds() { "
        t += "if constexpr (__is_same(D, V) || !__is_scalar(D) || !__is_scalar(V)) { return true; } "
        t += "else if constexpr (__is_same(D, bool)) { return false; } "
        t += "else if constexpr (!__is_arithmetic(D) || !__is_arithmetic(V)) { return __is_convertible(V, D); } "
        t += "else if constexpr (__is_integral(D)) { return __is_integral(V) && (__is_same(V, bool) || (sizeof(D) > sizeof(V) ? __is_signed(D) || __is_unsigned(V) : sizeof(D) == sizeof(V) && __is_signed(D) == __is_signed(V))); } "
        t += "else if constexpr (__is_integral(V) && sizeof(V) >= sizeof(D)) { return false; } else if constexpr (__is_integral(V)) { constexpr V h = static_cast<V>(static_cast<V>(1) << (sizeof(V) * 8 - 2)); constexpr V m = static_cast<V>(h - 1 + h + (__is_signed(V) ? 0 : h + h)); return static_cast<D>(m) - static_cast<D>(m - 1) == static_cast<D>(1); } "
        t += "else { return sizeof(D) > sizeof(V); } } "
        t += "template <class D> constexpr " + sz + " __kairo_named_range() { if constexpr (sizeof(D) == 2) { return static_cast<D>(257) == static_cast<D>(256) ? 3 : 2; } else { return sizeof(D); } } "
        t += "template <class D, class V> struct __kairo_named_fits { static constexpr bool number = false, value = ::__kairo_named_holds<D, V>(); }; "
        // a table is one of numbers that fit
        t += "template <class D, class F> struct __kairo_named_fits<D, __kairo_named_cell<F>> { static constexpr bool number = true, value = true; }; "
        // a cast makes an enum of any number, and an explicit constructor takes one: neither is asked for
        t += "template <class D, class V, class... L> struct __kairo_named_fits<D, __kairo_named_number<V, L...>> { static constexpr bool room() { if constexpr (__is_same(D, typename __kairo_named_number<V, L...>::type)) { return true; } else if constexpr (!__is_arithmetic(D) && !__is_convertible(typename __kairo_named_number<V, L...>::type, D)) { return false; } else { return (::__kairo_named_fits<D, __remove_cvref(L)>::value && ...); } } static constexpr bool number = true, value = room(); }; "
        t += "template <class D, bool N, unsigned long long H, unsigned long long M> struct __kairo_named_fits<D, " + li + "<N, H, M>> { static constexpr bool room() { if constexpr (::__kairo_named_class<D>) { return true; } else if constexpr (__is_same(D, bool) || !__is_arithmetic(D)) { return false; } else if constexpr (__is_floating_point(D)) { return ::__kairo_named_range<D>() > 2 || (H == 0 && M < 65520); } else { constexpr unsigned long long top = ~0ull >> (sizeof(D) < 8 ? 64 - sizeof(D) * 8 + __is_signed(D) : __is_signed(D)); return (!N || __is_signed(D)) && (sizeof(D) > 16 || (sizeof(D) == 16 ? H <= top || (N && H == top + 1 && M == 0) : H == 0 && (sizeof(D) > 8 || M <= top || (N && M == top + 1)))); } } static constexpr bool value = room(); }; "
        t += "template <class D, " + sz + " S, int X> struct __kairo_named_fits<D, " + fr + "<S, X>> { static constexpr bool room() { if constexpr (::__kairo_named_class<D>) { return true; } else if constexpr (__is_floating_point(D)) { return ::__kairo_named_range<D>() >= S && (sizeof(D) <= 8 || (X & (__is_same(D, long double) ? 1 : 2)) != 0); } else { return false; } } static constexpr bool value = room(); }; "
        // a type without the operator takes the number of the constant's own type
        t += "template <class D, bool I, int C> struct __kairo_named_fits<D, " + ol + "<I, C>> { static constexpr bool value = !__is_same(D, bool) && (!__is_integral(D) || static_cast<int>(sizeof(D) * 8) > C); }; "
        t += "template <class D, class V> constexpr decltype(auto) " + to + "(V&& v) noexcept { using B = typename __kairo_named_bare<D>::type; using F = __kairo_named_fits<B, __remove_cvref(decltype(::" + nw + "(static_cast<V&&>(v))))>; static_assert(F::value, \"a field of this instance's class has no room for the value its braces give it\"); if constexpr (F::number) { return ::" + lt + "([&]() noexcept -> B { return v.template get<B>(); }); } else { return static_cast<V&&>(v); } } "
        return t
    }

    /// `__kairo_atomic<T>`, the type `atomic T` is to C++, and the operations
    /// on it (PreambleHelper::AtomicLoad and the rows after it).
    ///   The class has no conversion to T, no assignment and no copy, so an
    ///   access that is not one of the calls is an error and never a plain
    ///   read or write. A record that holds one moves by its move
    ///   constructor, which loads.
    ///   Each operation is one C11 atomic, inline at every size the class
    ///   accepts. A constant evaluation has one thread and does the plain
    ///   operation, which clang can evaluate, for a scalar T: a `T?` pointer
    ///   is a class, which it cannot read out of an `_Atomic`.
    ///   `__kairo_atomic_as<T>` is T where it is not deduced, and `step`, the
    ///   type a `fetch_add` takes: of a pointer, a count of elements.
    ///   `__kairo_atomic_values(p).v` is the value of an atomic place, or of an
    ///   array of them, loaded one by one (_fmt_fields).
    ///   The deleted overloads of the f-string put make a place given to it an
    ///   error, where the general one would print an address. The put finds
    ///   only what is declared ahead of it, so this block goes first.
    prot fn _atomic_block(self) {
        var z   = LowerTargets::cxx_size_t()
        var byt = builtin_info(BuiltinKind::U8)->cxx.copy()
        var a   = LowerTargets::atomic_type()
        var ld = LowerTargets::preamble_helper(PreambleHelper::AtomicLoad)
        var pl              = a.copy() + "_plain"
        var rd              = a.copy() + "_read"
        var vs              = LowerTargets::atomic_values()
        var lines: [string]
        lines.push(
            "template <class T> struct " + a + " { static_assert(__atomic_always_lock_free(sizeof(_Atomic(T)), 0), \"this target cannot read and write an 'atomic' of this size in one lock-free operation\"); _Atomic(T) v; constexpr " + a + "() noexcept : v(T()) {} constexpr " + a + "(T x) noexcept : v(x) {} constexpr " + a + "(" + a + "&& o) noexcept : v(" + ld + "(" + LowerTargets::address_of(
                "o",
            ) + ")) {} " + a + "& operator=(const " + a + "&) = delete; };",
        )

        lines.push(
            "template <class T> struct " + a + "_as { using t = T; using step = T; }; template <class T> struct " + a + "_as<T*> { using t = T*; using step = decltype(static_cast<char*>(nullptr) - static_cast<char*>(nullptr)); };",
        )

        lines.push(
            self._atomic_op(
                PreambleHelper::AtomicLoad,
                "T",
                "",
            ) + "{ if constexpr (__is_scalar(T)) { if (__builtin_is_constant_evaluated()) return p->v; } return __c11_atomic_load(&p->v, O); }",
        )

        lines.push(
            self._atomic_op(
                PreambleHelper::AtomicStore,
                "T",
                "t x",
            ) + "{ if constexpr (__is_scalar(T)) { if (__builtin_is_constant_evaluated()) { p->v = x; return x; } } __c11_atomic_store(&p->v, x, O); return x; }",
        )

        // a float by its bits, as the instruction compares: 0.0 is not -0.0, and
        // a NaN is itself
        lines.push(
            "template <class T> constexpr bool " + a + "_same(T a, T b) noexcept { if constexpr (__is_floating_point(T)) { struct s { unsigned char v[sizeof(T)]; }; s x = __builtin_bit_cast(s, a), y = __builtin_bit_cast(s, b); for (unsigned i = 0; i < sizeof(T); ++i) if (x.v[i] != y.v[i]) return false; return true; } else return a == b; }",
        )

        lines.push(self._atomic_cas(PreambleHelper::AtomicCas, "strong"))
        lines.push(self._atomic_cas(PreambleHelper::AtomicCasWeak, "weak"))
        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicExchange,
                "exchange",
                "t",
                "x",
            ),
        )

        // an integer wraps, as an operator of Kairo's does
        lines.push(
            "template <class T> constexpr T " + a + "_sum(T a, typename ::" + a + "_as<T>::step b, bool minus) noexcept { if constexpr (__is_integral(T)) { T r{}; (void)(minus ? __builtin_sub_overflow(a, b, &r) : __builtin_add_overflow(a, b, &r)); return r; } else return minus ? a - b : a + b; }",
        )

        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchAdd,
                "fetch_add",
                "step",
                "::" + a + "_sum<T>(old, x, false)",
            ),
        )

        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchSub,
                "fetch_sub",
                "step",
                "::" + a + "_sum<T>(old, x, true)",
            ),
        )

        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchAnd,
                "fetch_and",
                "t",
                "old & x",
            ),
        )

        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchOr,
                "fetch_or",
                "t",
                "old | x",
            ),
        )

        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchXor,
                "fetch_xor",
                "t",
                "old ^ x",
            ),
        )

        // of a NaN and a number, the number, as the C11 ones
        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchMax,
                "fetch_max",
                "t",
                "(old < x || old != old) ? x : old",
            ),
        )

        lines.push(
            self._atomic_rmw(
                PreambleHelper::AtomicFetchMin,
                "fetch_min",
                "t",
                "(x < old || old != old) ? x : old",
            ),
        )

        lines.push(
            "template <class A> struct " + pl + "; template <class T> struct " + pl + "<::" + a + "<T>> { using t = T; }; template <class A, " + z + " N> struct " + pl + "<A[N]> { using t = typename ::" + pl + "<A>::t[N]; };",
        )

        lines.push(
            "template <class T> constexpr void " + rd + "(T& to, const ::" + a + "<T>& p) noexcept { to = ::" + ld + "(" + LowerTargets::address_of(
                "p",
            ) + "); } template <class E, class A, " + z + " N> constexpr void " + rd + "(E (&to)[N], const A (&p)[N]) noexcept { for (" + z + " i = 0; i < N; ++i) " + rd + "(to[i], p[i]); }",
        )

        lines.push(
            "template <class A> struct " + vs + " { typename ::" + pl + "<A>::t v; constexpr explicit " + vs + "(const A& p) noexcept : v{} { " + rd + "(v, p); } }; template <class A> " + vs + "(const A&) -> " + vs + "<A>;",
        )

        var put = "template <class B, class T> void " + LowerTargets::fmt_dyn() + "(B&, "
        var pr = "::" + a + "<T>&, const " + byt + "*, " + z + ", unsigned long long) = delete;"
        lines.push(put.copy() + "const " + pr + " " + put + pr)
        self._guarded_lines(LowerTargets::atomic_guard(), lines)
    }

    /// An operation of _atomic_block up to its body, on the place `p`: `ret`
    /// its result, `arg` its operand, a member of `__kairo_atomic_as<T>` and
    /// a name, "" for none. The order, SeqCst by default, is `O`: a constant,
    /// since a computed one is a switch over the operation's every form.
    priv fn _atomic_op(self,
                       h:         PreambleHelper,
                       const ret: string,
                       const arg: string,
                       seq:       u64 = 5) -> string {
        var a = "::" + LowerTargets::atomic_type()
        var s = f"template <int O = {seq}, class T> " + LowerTargets::attr_always_inline() + "constexpr " + ret + " " + LowerTargets::preamble_helper(
            h,
        )

        s += "(" + (if (h == PreambleHelper::AtomicLoad) => "const " else => "") + a + "<T>* p"
        if arg.size() > 0 {
            s += ", typename " + a + "_as<T>::" + arg
        }

        return s + ") noexcept "
    }

    /// The operation `h` that replaces the value `old` by `now` and yields
    /// `old`: C11's `c11`, its operand `x` the `ty` of `__kairo_atomic_as<T>`.
    priv fn _atomic_rmw(self,
                        h:         PreambleHelper,
                        const c11: string,
                        const ty:  string,
                        const now: string) -> string {
        return self._atomic_op(
            h,
            "T",
            ty.copy() + " x",
        ) + "{ if constexpr (__is_scalar(T)) { if (__builtin_is_constant_evaluated()) { T old = p->v; p->v = static_cast<T>(" + now + "); return old; } } return __c11_atomic_" + c11 + "(&p->v, x, O); }"
    }

    /// The compare-exchange `h`, C11's `kind` one. `e` points to the value
    /// expected, and gets the one found when they differ. The two orders are
    /// packed as LowerTargets::atomic_orders has them.
    priv fn _atomic_cas(self, h: PreambleHelper, const kind: string) -> string {
        var want = "typename ::" + LowerTargets::atomic_type() + "_as<T>::t x"
        return self._atomic_op(
            h,
            "bool",
            "t* e, " + want,
            LowerTargets::atomic_orders(5, 5),
        ) + "{ if constexpr (__is_scalar(T)) { if (__builtin_is_constant_evaluated()) { T old = p->v; if (::" + LowerTargets::atomic_type() + "_same<T>(old, *e)) { p->v = x; return true; } *e = old; return false; } } return __c11_atomic_compare_exchange_" + kind + "(&p->v, e, x, O & 7, O >> 3); }"
    }

    /// `lines` at the head of the unit, once per unit; a header, which more
    /// than one file includes, has them under `guard`.
    priv fn _guarded_lines(self, const guard: string, const lines: [string]) {
        var at     = self._tu_at()
        var header = self._plan->mode() == PlanMode::Header
        if header {
            self._cg->out()->directive(at, "#ifndef " + guard)
            self._cg->out()->directive(at, "#define " + guard)
        }

        for var i: usize = 0; i < lines.size(); ++i {
            self._cg->out()->spell(at, lines[i])
            self._cg->out()->brk()
        }

        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// Zero-sized types (Compiler/Spec ZeroSizedTypes, lowering): C++ gives
    /// an empty class one byte, Kairo none.
    ///   `__kairo_pn`       placement through a tag of Kairo's own: no
    ///                      `<new>`, and no clash with it in either order;
    ///   `__kairo_zf<Z, I, O>` a zero-sized field (zst_field_wrapped): an
    ///                      empty class, distinct per field index I and
    ///                      owning record O, so no two wrappers in one
    ///                      object (a nested record's included) are one
    ///                      type and all may share an address, aligned like
    ///                      Z, holding its Z at its own address. The
    ///                      trivial form keeps the record trivially
    ///                      copyable; the other runs Z's constructor,
    ///                      copy, move and destructor once each;
    ///   `__kairo_sizeof<T>`, `__kairo_alignof<T>`  Kairo's answers: 0 for a
    ///                      zero-sized T, which is an empty class
    ///                      `__kairo_zst_mark` names (an imported empty
    ///                      class, or one deriving from a marked one, keeps
    ///                      C++'s size), and void.
    priv fn _zst_helpers(self, header: bool) {
        var at = self._tu_at()
        var sz = LowerTargets::cxx_size_t()
        var pn = LowerTargets::placement_tag()
        var zf = LowerTargets::zst_field()
        var za = LowerTargets::zst_array_class()
        var mk = LowerTargets::zst_mark()
        var nw = "::new ((void*)this, ::" + pn + "{}) Z"
        self._placement_block()
        self._later_block()

        // Declared for every C++ level: a header is plain C++17 too, and
        // only a record holding a zero-sized member needs their C++20
        // definitions, so a C++17 includer of one fails to compile
        self._cg->out()->spell(
            at,
            "template <class Z, int I, class O> struct " + zf + "; template <class Z, " + sz + " N> struct " + za + ";",
        )

        if header {
            self._cg->out()->directive(at, "#if __cplusplus >= 202002L")
        }

        var g = "Z& get() noexcept { return *reinterpret_cast<Z*>(this); } const Z& get() const noexcept { return *reinterpret_cast<const Z*>(this); }"
        // a field's value is at record + offsetof (Kairo's), which is the
        // wrapper's address plus its record's answer O::__kairo_zk for
        // index I (Speller::field_offsets); a wrapper with no such record
        // is at its own address. Built, read and destroyed there alike.
        var zd = LowerTargets::zst_offset_type()
        var zk = LowerTargets::zst_offset()
        var zi = "::" + LowerTargets::zst_index() + "<I>{}"
        self._cg->out()->spell(
            at,
            "template <int I> struct " + LowerTargets::zst_index() + " {}; using " + zd + " = decltype(static_cast<char*>(nullptr) - static_cast<char*>(nullptr)); constexpr " + zd + " " + LowerTargets::zst_align_up() + "(" + zd + " e, " + zd + " a) noexcept { return (e + a - 1) / a * a; }",
        )

        var fg = "static constexpr ::" + zd + " __kairo_dz() noexcept { if constexpr (requires { O::" + zk + "(" + zi + "); }) return O::" + zk + "(" + zi + "); else return 0; } "
        fg += "void* __kairo_at() const noexcept { return const_cast<char*>(reinterpret_cast<const char*>(this)) + __kairo_dz(); } "
        fg += "Z& get() noexcept { return *reinterpret_cast<Z*>(__kairo_at()); } const Z& get() const noexcept { return *reinterpret_cast<const Z*>(__kairo_at()); }"
        var fnw = "::new (__kairo_at(), ::" + pn + "{}) Z"
        // an element's value where it is used; run for its effects only
        // where Z is trivial and there is nothing to build
        var now  = "::" + LowerTargets::later_now() + "(static_cast<A&&>(a))"
        var each = "(void)" + now
        var t    = "template <class Z, int I, class O> struct alignas(Z) " + zf + " { "
        t += zf.copy() + "() noexcept(noexcept(Z())) requires __is_constructible(Z) { " + fnw + "(); } "
        t += zf.copy() + "(const Z& z) { " + fnw + "(z); } "
        t += zf.copy() + "(Z&& z) { " + fnw + "(static_cast<Z&&>(z)); } "
        // a deferred Z is built here, at Z's address
        var lf = "(::" + LowerTargets::later() + "<F>&& l) "
        var lq = "template <class F> requires ::" + LowerTargets::later_fits() + "<Z, ::" + LowerTargets::later() + "<F>> "
        t += lq.copy() + zf + lf + "{ " + fnw + "(l.f()); } "
        // not explicit: a list literal builds a wrapped `[Z; N]` field
        t += "template <class... A> requires __is_constructible(Z, A...) " + zf + "(A&&... a) { " + fnw + "(static_cast<A&&>(a)...); } "
        t += zf.copy() + "(const " + zf + "& o) requires __is_constructible(Z, const Z&) { " + fnw + "(o.get()); } "
        t += zf.copy() + "(" + zf + "&& o) requires __is_constructible(Z, Z&&) { " + fnw + "(static_cast<Z&&>(o.get())); } "
        t += zf.copy() + "& operator=(const " + zf + "& o) requires __is_assignable(Z&, const Z&) { get() = o.get(); return *this; } "
        t += zf.copy() + "& operator=(" + zf + "&& o) requires __is_assignable(Z&, Z&&) { get() = static_cast<Z&&>(o.get()); return *this; } "
        t += "~" + zf + "() { get().~Z(); } " + fg + " };"
        self._cg->out()->spell(at, t)
        self._cg->out()->spell(
            at,
            "template <class Z, int I, class O> requires __is_trivially_constructible(Z) && __is_trivially_copyable(Z) && __is_trivially_destructible(Z) struct alignas(Z) " + zf + "<Z, I, O> { " + zf + "() = default; " + lq + "constexpr " + zf + lf + "noexcept { (void)l.f(); } template <class... A> requires (sizeof...(A) > 0 && __is_constructible(Z, A...)) constexpr " + zf + "(A&&... a) noexcept { (" + each + ", ...); } " + fg + " };",
        )

        // an ADT payload's storage where every payload is zero-sized: built
        // only from values (the live variant's constructor), never by
        // default, as a union member; get() keeps the value category
        var st = LowerTargets::zst_store()
        t = "template <class Z, int I> struct alignas(Z) " + st + " { " + st + "() = default; "
        t += "template <class... A> requires (sizeof...(A) > 0 && !(... || __is_same(__remove_cvref(A), " + st + "))) " + st + "(A&&... a) { " + nw + "{static_cast<A&&>(a)...}; } "
        t += "Z& get() & noexcept { return *reinterpret_cast<Z*>(this); } const Z& get() const& noexcept { return *reinterpret_cast<const Z*>(this); } "
        t += "Z&& get() && noexcept { return static_cast<Z&&>(*reinterpret_cast<Z*>(this)); } };"
        self._cg->out()->spell(at, t)
        // a zero-sized enum's tag: one value, stored nowhere
        var zt = LowerTargets::zst_tag_store()
        self._cg->out()->spell(
            at,
            "template <class E> struct " + zt + " { " + zt + "() = default; constexpr " + zt + "(E) noexcept {} constexpr operator E() const noexcept { return E{}; } };",
        )

        // `[Z; N]`, Z zero-sized: N elements at one address, built in
        // index order and destroyed in reverse; the index is checked at the
        // use (`__kairo_ix`). The trivial form stays trivially copyable.
        var ix = "template <class... A> requires (sizeof...(A) == N && (... && ::" + LowerTargets::later_fits() + "<Z, A>)) "
        var zg = g.copy() + " static constexpr " + sz + " size() noexcept { return N; } Z& operator[](" + sz + ") noexcept { return get(); } const Z& operator[](" + sz + ") const noexcept { return get(); }"
        var lp  = "for (" + sz + " i = 0; i < N; ++i) "
        var hdr = "template <class Z, " + sz + " N> struct alignas(Z) " + za + " { "
        t = hdr.copy() + za + "() requires __is_constructible(Z) { " + lp + nw + "(); } "
        t += ix.copy() + za + "(A&&... a) { (" + nw + "(" + now + "), ...); } "
        t += za.copy() + "(const " + za + "& o) requires __is_constructible(Z, const Z&) { " + lp + nw + "(o.get()); } "
        t += za.copy() + "(" + za + "&& o) requires __is_constructible(Z, Z&&) { " + lp + nw + "(static_cast<Z&&>(o.get())); } "
        t += za.copy() + "& operator=(const " + za + "& o) requires __is_assignable(Z&, const Z&) { " + lp + "get() = o.get(); return *this; } "
        t += za.copy() + "& operator=(" + za + "&& o) requires __is_assignable(Z&, Z&&) { " + lp + "get() = static_cast<Z&&>(o.get()); return *this; } "
        t += "~" + za + "() { for (" + sz + " i = N; i > 0; --i) get().~Z(); } " + zg + " };"
        self._cg->out()->spell(at, t)
        t = "template <class Z, " + sz + " N> requires __is_trivially_constructible(Z) && __is_trivially_copyable(Z) && __is_trivially_destructible(Z) struct alignas(Z) " + za + "<Z, N> { "
        t += za.copy() + "() = default; " + ix + "constexpr " + za + "(A&&... a) noexcept { (" + each + ", ...); } " + zg + " };"
        self._cg->out()->spell(at, t)
        // The mark is specialized after each Kairo type that may be
        // zero-sized (_zst_marks), or, for one global scope cannot name, is
        // the type's own `__kairo_zst_tag`; a class inheriting that tag is
        // not the tag's type. Under C++17 nothing is zero-sized.
        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr bool " + mk + " = requires { requires __is_same(typename T::" + LowerTargets::zst_tag() + ", T); };",
        )

        if header {
            self._cg->out()->directive(at, "#else")
            self._cg->out()->spell(
                at,
                "template <class T> inline constexpr bool " + mk + " = false;",
            )

            self._cg->out()->directive(at, "#endif")
        }

        self._cg->out()->spell(
            at,
            "template <class Z, " + sz + " N> inline constexpr bool " + mk + "<" + za + "<Z, N>> = true;",
        )

        // a zero-sized union is memberless, and C++ calls no union empty
        var zs = "__kairo_is_zst"
        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr bool " + zs + " = (__is_empty(T) || __is_union(T)) && " + mk + "<__remove_cv(T)>;",
        )

        self._cg->out()->spell(
            at,
            "template <> inline constexpr bool " + zs + "<void> = true;",
        )

        var so = LowerTargets::kairo_sizeof()
        var ao = LowerTargets::kairo_alignof()
        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr " + sz + " " + so + " = " + zs + "<T> ? 0 : sizeof(T);",
        )

        self._cg->out()->spell(
            at,
            "template <> inline constexpr " + sz + " " + so + "<void> = 0;",
        )

        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr " + sz + " " + ao + " = alignof(T);",
        )

        self._cg->out()->spell(
            at,
            "template <> inline constexpr " + sz + " " + ao + "<void> = 1;",
        )

        // `__kairo_m<T, I>`: T, or its wrapper where T is zero-sized (void's
        // is the unit's); `__kairo_mv` reads either as the T. The member is
        // `[[no_unique_address]]`, which lets the next field into a class's
        // tail padding: a class T that is not zero-sized and has such
        // padding (the probe's byte lands inside it) is held whole in
        // `__kairo_mf<T>`, so the record lays out as with a plain T field
        var m  = LowerTargets::zst_member()
        var mv = LowerTargets::zst_member_value()
        var mf = LowerTargets::zst_member_whole()
        // void's member and element, defined once per unit (_unit_block)
        self._unit_block()

        // enable-if, not `requires`: C++17 reads this one
        var ok = mf.copy() + "_if"
        self._cg->out()->spell(
            at,
            "template <bool B> struct " + ok + " {}; template <> struct " + ok + "<true> { using t = int; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T> struct " + mf + " { T v; " + mf + "() = default; template <class... A, typename " + ok + "<(sizeof...(A) > 0 && !(... || __is_same(__remove_cvref(A), " + mf + ")) && __is_constructible(T, A...))>::t = 0> constexpr " + mf + "(A&&... a) : v(static_cast<A&&>(a)...) {} };",
        )

        self._cg->out()->spell(
            at,
            "template <class T, int I, class O, bool Z = " + zs + "<T>, bool C = (__is_class(T) || __is_union(T))> struct " + m + "_t { using t = T; };",
        )

        var pr = mf.copy() + "_probe"
        var pk = mf.copy() + "_pick"
        self._cg->out()->spell(
            at,
            "template <class T> struct " + pr + " { " + self._spell->nua() + "T t; char c; }; template <class T, bool W = (sizeof(" + pr + "<T>) <= sizeof(T))> struct " + pk + " { using t = T; }; template <class T> struct " + pk + "<T, true> { using t = " + mf + "<T>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T, int I, class O> struct " + m + "_t<T, I, O, false, true> { using t = typename " + pk + "<T>::t; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T, int I, class O, bool C> struct " + m + "_t<T, I, O, true, C> { using t = " + zf + "<T, I, O>; };",
        )

        self._cg->out()->spell(
            at,
            "template <int I, class O, bool C> struct " + m + "_t<void, I, O, true, C> { using t = " + zf + "<" + LowerTargets::unit_type() + ", I, O>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T, int I, class O> using " + m + " = typename " + m + "_t<T, I, O>::t;",
        )

        self._cg->out()->spell(
            at,
            "template <class T> constexpr T&& " + mv + "(T&& m) noexcept { return static_cast<T&&>(m); }",
        )

        self._cg->out()->spell(
            at,
            "template <class T> constexpr T& " + mv + "(" + mf + "<T>& m) noexcept { return m.v; } template <class T> constexpr const T& " + mv + "(const " + mf + "<T>& m) noexcept { return m.v; } template <class T> constexpr T&& " + mv + "(" + mf + "<T>&& m) noexcept { return static_cast<T&&>(m.v); }",
        )

        self._cg->out()->spell(
            at,
            "template <class Z, int I, class O> constexpr Z& " + mv + "(" + zf + "<Z, I, O>& m) noexcept { return m.get(); }",
        )

        self._cg->out()->spell(
            at,
            "template <class Z, int I, class O> constexpr const Z& " + mv + "(const " + zf + "<Z, I, O>& m) noexcept { return m.get(); }",
        )

        self._cg->out()->spell(
            at,
            "template <class Z, int I, class O> constexpr Z&& " + mv + "(" + zf + "<Z, I, O>&& m) noexcept { return static_cast<Z&&>(m.get()); }",
        )

        // an ADT payload's store reads as its payload the same way
        self._cg->out()->spell(
            at,
            "template <class Z, int I> constexpr Z& " + mv + "(" + st + "<Z, I>& m) noexcept { return m.get(); } template <class Z, int I> constexpr const Z& " + mv + "(const " + st + "<Z, I>& m) noexcept { return m.get(); } template <class Z, int I> constexpr Z&& " + mv + "(" + st + "<Z, I>&& m) noexcept { return static_cast<" + st + "<Z, I>&&>(m).get(); }",
        )

        var zat = LowerTargets::zst_array()
        self._cg->out()->spell(
            at,
            "template <class E, " + sz + " N, class R, bool Z = (N == 0 || " + zs + "<E>)> struct " + zat + "_t { using t = R; }; template <class E, " + sz + " N, class R> struct " + zat + "_t<E, N, R, true> { using t = " + za + "<E, N>; }; template <" + sz + " N, class R> struct " + zat + "_t<void, N, R, true> { using t = " + za + "<" + LowerTargets::unit_type() + ", N>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class E, " + sz + " N, class R> using " + zat + " = typename " + zat + "_t<E, N, R>::t;",
        )

        self._cg->out()->spell(
            at,
            "template <class T, class I> constexpr I " + LowerTargets::zst_step() + "(I i) noexcept { if constexpr (" + zs + "<T> && !__is_void(T)) return 0; else return i; }",
        )

        self._cg->out()->brk()
    }

    /// `__kairo_dm` of a field's member wrappers (_zst_helpers) answers as
    /// what they hold; written by whichever of the two blocks comes second,
    /// after that block's own guard closes. In a header it has a guard of its
    /// own, so no include order loses it.
    priv fn _zst_dm_specs(self, header: bool) {
        var at = self._tu_at()
        var dm = LowerTargets::dm_trait()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::zst_dm_guard(),
            )

            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::zst_dm_guard(),
            )
        }

        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr bool " + dm + "<" + LowerTargets::zst_member_whole() + "<T>> = " + dm + "<T>;",
        )

        self._cg->out()->spell(
            at,
            "template <class Z, int I, class O> inline constexpr bool " + dm + "<" + LowerTargets::zst_field() + "<Z, I, O>> = " + dm + "<Z>;",
        )

        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// The Panic lang item's preamble (Compiler/Spec/Panic.md#layout, §1.3),
    /// after _panic_set_helpers (the type id it reads):
    ///   `__kairo_nv<T>`         T, or the unit (_zst_helpers) for void;
    ///   `__kairo_max_align<P...>(f)`      max(f, alignof(P)...).
    priv fn _panic_helpers(self, en: *Declarations::EnumDecl?) {
        var u  = builtin_info(BuiltinKind::U32)->cxx.copy()
        var at = self._tu_at()
        self._unit_block()
        var vs = LowerTargets::void_unit_trait()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + vs + " { using type = T; };",
        )

        self._cg->out()->spell(
            at,
            "template <> struct " + vs + "<void> { using type = " + LowerTargets::unit_type() + "; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T> using " + LowerTargets::void_unit() + " = typename " + vs + "<T>::type;",
        )

        self._cg->out()->spell(
            at,
            "template <class... P> constexpr " + u + " " + LowerTargets::max_align() + "(" + u + " f) noexcept { " + u + " a = f; ((a = (alignof(P) > a) ? static_cast<" + u + ">(alignof(P)) : a), ...); return a; }",
        )

        self._cg->out()->brk()
        self._raw_slot_helpers(self._plan->mode() == PlanMode::Header)
        self._fwd_helpers(unwrap!(en))
    }

    /// The type id helpers of a panic set (Compiler/Spec/Panic.md#layout, §1.3):
    ///   `__kairo_tid<E>`        incomplete: an element type with no
    ///                           specialization (no id from Sema) is a
    ///                           compile error, never a silent tag 0;
    ///   `__kairo_type_id<E>`    the id, read off the specialization;
    /// then `__kairo_pset<P, T, E...>` (Compiler/Spec/Panic.md#generic-bodies): a panic result whose set
    /// names a type parameter, ordered by C++ at each instance: the
    /// elements deduplicated and sorted by type id, Sema's canonical order
    /// (§1.3), so a generic function's `Panic<i32, T, A>` at T = B is the
    /// `Panic<i32, A, B>` (or at T = A the `Panic<i32, A>`) every concrete
    /// former of that set names. Insertion over a type list; two types with
    /// one id are a collision (Sema reports one it can see; this stops one
    /// only C++ sees, an instance a kcc host makes). Every element needs its
    /// `__kairo_tid`: one nobody gave an id is a compile error, never tag 0.
    priv fn _panic_set_helpers(self) {
        var u  = builtin_info(BuiltinKind::U32)->cxx.copy()
        var at = self._tu_at()
        var ti = LowerTargets::type_id_trait()
        self._cg->out()->spell(at, "template <class E> struct " + ti + ";")
        self._cg->out()->spell(
            at,
            "template <class E> inline constexpr " + u + " " + LowerTargets::type_id() + " = " + ti + "<E>::value;",
        )

        var tl  = LowerTargets::panic_set_list()
        var ins = LowerTargets::panic_set_insert()
        var ia  = LowerTargets::panic_set_insert_at()
        var cn  = LowerTargets::panic_set_cons()
        var so  = LowerTargets::panic_set_sort()
        var ap  = LowerTargets::panic_set_apply()
        var al  = LowerTargets::panic_set_alias()
        var tid = "::" + LowerTargets::type_id()
        var tp  = "template <class, class...> class P"
        self._cg->out()->spell(
            at,
            "template <class... E> struct " + tl + " {};",
        )

        self._cg->out()->spell(
            at,
            "template <class H, class L> struct " + cn + ";",
        )

        self._cg->out()->spell(
            at,
            "template <class H, class... R> struct " + cn + "<H, " + tl + "<R...>> { using type = " + tl + "<H, R...>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class X, class L> struct " + ins + ";",
        )

        self._cg->out()->spell(
            at,
            "template <int C, class X, class H, class... R> struct " + ia + ";",
        )

        self._cg->out()->spell(
            at,
            "template <class X> struct " + ins + "<X, " + tl + "<>> { using type = " + tl + "<X>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class X, class H, class... R> struct " + ia + "<-1, X, H, R...> { using type = " + tl + "<X, H, R...>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class X, class H, class... R> struct " + ia + "<0, X, H, R...> { " + "static_assert(__is_same(X, H), \"two types with one panic type id cannot be in one panic set\"); using type = " + tl + "<H, R...>; };",
        )

        self._cg->out()->spell(
            at,
            "template <class X, class H, class... R> struct " + ia + "<1, X, H, R...> { using type = typename " + cn + "<H, typename " + ins + "<X, " + tl + "<R...>>::type>::type; };",
        )

        self._cg->out()->spell(
            at,
            "template <class X, class H, class... R> struct " + ins + "<X, " + tl + "<H, R...>> : " + ia + "<(" + tid + "<X> < " + tid + "<H>) ? -1 : ((" + tid + "<X> == " + tid + "<H>) ? 0 : 1), X, H, R...> {};",
        )

        self._cg->out()->spell(
            at,
            "template <class L, class... E> struct " + so + " { using type = L; };",
        )

        self._cg->out()->spell(
            at,
            "template <class L, class X, class... E> struct " + so + "<L, X, E...> : " + so + "<typename " + ins + "<X, L>::type, E...> {};",
        )

        self._cg->out()->spell(
            at,
            "template <" + tp + ", class T, class L> struct " + ap + ";",
        )

        self._cg->out()->spell(
            at,
            "template <" + tp + ", class T, class... E> struct " + ap + "<P, T, " + tl + "<E...>> { using type = P<T, E...>; };",
        )

        self._cg->out()->spell(
            at,
            "template <" + tp + ", class T, class... E> using " + al + " = typename " + ap + "<P, T, typename " + so + "<" + tl + "<>, E...>::type>::type;",
        )

        self._cg->out()->brk()
    }

    /// `__kairo_raw<T>` (Compiler/Spec/Panic.md#paniclowering): storage for a T that the path
    /// which never fills it never builds: a union, so its empty
    /// constructor and destructor leave the member alone. Filled once by
    /// placement into `__kairo_b` (EmitIR, PanicOp::SlotPut: the box brings
    /// its own placement `new`, so no <new>), read once by `__kairo_take()`,
    /// which moves the value out and destroys the box: from there the value
    /// is an ordinary local, which every exit destroys.
    priv fn _raw_slot_helpers(self, header: bool) {
        // Written with the Panic helpers or alone (a C++ arm's slot), once
        // per C++ TU: its own guard in a header, either way.
        if self.written.has(HelperBlock::RawSlot) {
            return
        }

        self.written.set(HelperBlock::RawSlot)
        var at = self._tu_at()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::raw_slot_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::raw_slot_guard(),
            )
        }

        var bx = LowerTargets::raw_box()
        var bm = LowerTargets::raw_box_member()
        var bv = LowerTargets::raw_box_value()
        var rs = LowerTargets::raw_slot()
        var nx = self._adt_noexcept()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + bx + " { static void* operator new(decltype(sizeof(0)), void* p) noexcept { return p; } T " + bv + "; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> union " + rs + " { " + bx + "<T> " + bm + "; " + rs + "() noexcept {} ~" + rs + "() noexcept {} " + rs + "(const " + rs + "&) = delete; " + "T " + LowerTargets::raw_take() + "()" + nx + " { T r(static_cast<T&&>(" + bm + "." + bv + ")); " + bm + ".~" + bx + "<T>(); return r; } };",
        )

        self._cg->out()->brk()
        self._gen_panic_helpers()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// `__kairo_gaddr(e)` (Compiler/Spec/Panic.md#generators): the address of
    /// the error a generator that may panic gives for its last suspension. The
    /// error is a temporary of the `co_yield` that gives it, so it lives in
    /// the frame until the frame is destroyed.
    priv fn _gen_panic_helpers(self) {
        self._cg->out()->spell(
            self._tu_at(),
            "template <class P> void* " + LowerTargets::gen_panic_addr() + "(P&& v) noexcept { return const_cast<void*>(static_cast<const void*>(" + LowerTargets::address_of(
                "v",
            ) + ")); }",
        )

        self._cg->out()->brk()
    }

    /// `::__kairo_dm<T>`: true only for a type whose moved-from object need
    /// not be destroyed. False here, for every type; each class Sema calls
    /// destructive (ClassDecl::destructive) specializes it beside its
    /// definition (_dm_specs). A template body or a helper that skips a
    /// moved-from object's destructor asks it, never its own predicate.
    /// The zero-sized wrappers' specializations, when this block comes after
    /// theirs, stand outside its header guard (_zst_dm_specs).
    priv fn _dm_trait_helper(self, header: bool) {
        if self.written.has(HelperBlock::DmTrait) {
            return
        }

        self.written.set(HelperBlock::DmTrait)
        var at = self._tu_at()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::dm_trait_guard(),
            )

            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::dm_trait_guard(),
            )
        }

        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr bool " + LowerTargets::dm_trait() + " = false;",
        )

        var zst = self.written.has(HelperBlock::Zst)
        if zst && !header {
            self._zst_dm_specs(false)
        }

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr bool " + LowerTargets::value_form_trait() + " = false;",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
            if zst {
                self._zst_dm_specs(true)
            }
        }
    }

    /// The plain structs that stand for a record T in a signature C shares
    /// (Speller::c_carrier), and the conversion to one and back. `v`'s type
    /// is chosen where a carrier is laid out, not where it is named, so a
    /// declaration names one of a T it only declares. `E v[N]` needs T to be
    /// N of E and nothing more; a T with padding, or aligned past its size,
    /// is its bytes, as C passes it.
    priv fn _c_pass_helpers(self, header: bool) {
        var at = self._tu_at()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::c_pass_guard(),
            )

            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::c_pass_guard(),
            )
        }

        var hv = LowerTargets::c_floats()
        var ag = LowerTargets::c_bytes()
        self._cg->out()->spell(
            at,
            "template <class T, class E, unsigned N, bool> struct " + hv + "_v { typedef unsigned char type[sizeof(T)]; }; template <class T, class E, unsigned N> struct " + hv + "_v<T, E, N, true> { typedef E type[N]; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T, class E, unsigned N> struct alignas(T) " + hv + " { typename " + hv + "_v<T, E, N, sizeof(T) == N * sizeof(E)>::type v; }; template <class T> struct alignas(T) " + ag + " { unsigned char v[sizeof(T)]; };",
        )

        self._cg->out()->brk()
        var ct = LowerTargets::c_trait()
        self._c_trait_helpers()
        self._cg->out()->spell(
            at,
            "template <class T> using " + LowerTargets::c_result_trait() + " = typename " + ct + "<T>::r; template <class T, class P> using " + LowerTargets::c_param_trait() + " = typename " + ct + "<T>::template p<P>;",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class C, class T> " + LowerTargets::attr_always_inline() + "constexpr C " + LowerTargets::c_cast() + "(T& v) noexcept { if constexpr (__is_same(C, T) || __is_reference(C)) { return static_cast<C&&>(v); } else { return __builtin_bit_cast(C, v); } }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class K, class C> struct " + LowerTargets::c_fn() + ";",
        )

        self._cg->out()->brk()
        self._c_fn_helper()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// LowerTargets::c_trait where nothing specializes it: the record's own
    /// word (Speller::c_mark), which `_m` finds and `_d` reads. `_a` holds
    /// the answers, and `_c` picks the first two: 0 T itself, 1 its bytes, 2
    /// its N floats E. An answer that would be a guess is refused: of a class
    /// not complete yet, and of one whose floats its list leaves open.
    priv fn _c_trait_helpers(self) {
        var at = self._tu_at()
        var ct = LowerTargets::c_trait()
        var cm = LowerTargets::c_mark()
        var ag = "::" + LowerTargets::c_bytes() + "<T>"
        var hv = "::" + LowerTargets::c_floats() + "<T, E, N>"
        var s  = "template <class T, class = void> struct " + ct + "_m { typedef void t; }; "
        s += "template <class T> struct " + ct + "_m<T, decltype(static_cast<typename T::" + cm + "*>(nullptr), void())> { typedef typename T::" + cm + " t; }; "
        s += "template <class T, class = void> inline constexpr int " + ct + "_c = 4; "
        s += "template <class T> inline constexpr int " + ct + "_c<T, decltype(void(sizeof(T)))> = __is_trivially_copyable(T) ? 1 : 0;"
        self._cg->out()->spell(at, s)
        self._cg->out()->brk()
        s = "template <class T, int K, class E, unsigned N> struct " + ct + "_a { static_assert(K != 3, \"an 'unsafe fn' type passes a generic record by value, and its fields do not tell whether C passes it in floating-point registers: pass a pointer to it\"); static_assert(K != 4, \"an 'unsafe fn' type passes a record by value inside that record's own definition: pass a pointer to it\"); typedef T r; template <class P> using p = P; }; "
        s += "template <class T, class E, unsigned N> struct " + ct + "_a<T, 1, E, N> { typedef " + ag + " r; template <class P> using p = P; }; "
        s += "template <class T, class E, unsigned N> struct " + ct + "_a<T, 2, E, N> { typedef " + hv + " r; template <class P> using p = r; };"
        self._cg->out()->spell(at, s)
        self._cg->out()->brk()
        s = "template <class T, class M> struct " + ct + "_d : ::" + ct + "_a<T, (__is_class(T) || __is_union(T)) && ::" + ct + "_c<T> == 4 ? 4 : 0, void, 0> {}; "
        s += "template <class T> struct " + ct + "_d<T, void(T*)> : ::" + ct + "_a<T, ::" + ct + "_c<T>, void, 0> {}; "
        s += "template <class T, class E, class... F> struct " + ct + "_d<T, void(T*, E*, F*...)> : ::" + ct + "_a<T, ::" + ct + "_c<T> != 1 ? ::" + ct + "_c<T> : (__is_scalar(E) && !__is_floating_point(E)) || ((__is_scalar(F) && (!__is_floating_point(F) || (__is_floating_point(E) && sizeof(F) != sizeof(E)))) || ...) ? 1 : !(__is_same(E, F) && ...) || __is_class(E) || __is_union(E) || __is_array(E) ? 3 : sizeof...(F) < 4 ? 2 : 1, E, sizeof...(F) + 1> {}; "
        s += "template <class T> struct " + ct + " : ::" + ct + "_d<T, typename ::" + ct + "_m<T>::t> {};"
        self._cg->out()->spell(at, s)
        self._cg->out()->brk()
    }

    /// LowerTargets::c_trait's specialization for every record this stream
    /// names (Speller::c_trait_spec), at global scope after the forward
    /// declarations they name and before any definition or body could use
    /// one. Not for an instance whose arguments name a nested record: its
    /// name needs the outer one complete.
    priv fn _c_trait_specs(self, header: bool) {
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier == PlanTier::FwdDecls
                && e->scope == &null
                && e->witness == &null
                && e->decl != &null
                && DeclFacts::decl_generic_params(e->decl).size() == 0
                && !DeclFacts::decl_is_instance(e->decl) {
                self._c_trait_spec(unwrap!(e->decl), header)
            }
        }

        var unsafe *insts = self._plan->instances()
        for var i: usize = 0; i < insts->size(); ++i {
            var *e = (*insts)[i]
            if e->decl != &null
                && !e->dep_args
                && !isa_and_present<Declarations::FunctionDecl>(e->primary)
                && !DeclFacts::decl_is_imported(e->primary)
                && !self._plan->value_param_record(e->primary, &null)
                && !self._names_nested(e) {
                self._c_trait_spec(unwrap!(e->decl), header)
            }
        }
    }

    priv fn _names_nested(self, e: *InstanceEntry) -> bool {
        for var i: usize = 0; i < e->args.size(); ++i {
            if Spell::Speller::names_nested(e->args[i]) {
                return true
            }
        }

        return false
    }

    /// One of them, once in this C++ TU (tid_seen, as _type_id_specs).
    priv fn _c_trait_spec(self, d: *Decl, header: bool) {
        var s = self._spell->c_trait_spec(d)
        if s.size() == 0 {
            return
        }

        var key = panic_fnv64(s)
        if !self._first_in_tu(key) {
            return
        }

        var at = self._at(d)
        var g  = LowerTargets::c_trait_guard(key)
        if header {
            self._cg->out()->directive(at, "#ifndef " + g)
            self._cg->out()->directive(at, "#define " + g)
        }

        self._cg->out()->spell(at, s)
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// LowerTargets::c_fn. Only the parameters and the result with a carrier
    /// are converted; the others go through as they are, by reference or
    /// moved. Each function ends an exception only where its pointer's type or
    /// the function behind it does: `X` is the pointer's own specification.
    /// `fw` is the plain type's for both, so a function has one address in
    /// the two; `ft` stands for one that may throw where `X` forbids it.
    priv fn _c_fn_helper(self) {
        var ai = LowerTargets::attr_always_inline()
        var cv = LowerTargets::c_cast()
        var cf = LowerTargets::c_fn()
        var fw = "::" + cf + "<R(A...), Q(B...)>::template fw<F>"
        var s = "template <class R, class... A, class Q, class... B, bool X> struct " + cf + "<R(A...), Q(B...) noexcept(X)> { typedef Q (*C)(B...) noexcept(X); C p;"
        s += " template <class F> " + ai + "static Q go(F f, B&... b) noexcept(noexcept(f(" + cv + "<A>(b)...))) { if constexpr (__is_same(Q, R)) { return f(" + cv + "<A>(b)...); } else { R r = f(" + cv + "<A>(b)...); return " + cv + "<Q>(r); } }"
        s += " template <auto F> static Q fw(B... b) noexcept(noexcept(go(F, b...))) { return go(F, b...); }"
        s += " template <auto F> static Q ft(B... b) noexcept { return go(F, b...); }"
        s += " template <auto F> static constexpr C " + LowerTargets::c_fn_at() + "() noexcept { if constexpr (__is_convertible(decltype(F), C)) { return F; } else if constexpr (__is_convertible(decltype(&" + fw.copy() + "), C)) { return &" + fw + "; } else { return &ft<F>; } }"
        s += " template <class F> static Q by(B... b) noexcept(X || noexcept(go(F{}, b...))) { return go(F{}, b...); }"
        s += " template <class F> static constexpr C " + LowerTargets::c_fn_of() + "(F) noexcept { return &by<F>; }"
        s += " " + ai + "constexpr R operator()(A... a) const noexcept(X) { if constexpr (__is_same(Q, R)) { return p(" + cv + "<B>(a)...); } else { Q q = p(" + cv + "<B>(a)...); return " + cv + "<R>(q); } } };"
        self._cg->out()->spell(self._tu_at(), s)
        self._cg->out()->brk()
    }

    /// A by-value parameter of a type that may be destructive
    /// (Compiler/Spec/Ownership.md#by-value-parameters), after the trait
    /// they ask:
    ///
    ///   `::__kairo_param<T>`  the parameter's type in a signature where
    ///     only an instance knows `T`: `T&&` where `::__kairo_dm<T>`, `T`
    ///     elsewhere. A non-deduced context, so a call names `T`.
    ///   `::__kairo_pass<T>(e)`  an argument handed to a parameter its
    ///     callee ends. Where `::__kairo_dm<T>` it is a union that holds
    ///     the `T` built from `e` in place and converts to `T&&`: nothing
    ///     destroys the object the callee moved out of. Elsewhere it is
    ///     `T(e)`, the prvalue the by-value parameter is built from.
    ///   `::__kairo_pc<T>`  the guard of a parameter its body consumes: at
    ///     every exit where `live` is still set it moves the value into a
    ///     temporary and destroys that, so the caller's object is left
    ///     moved-from on every path.
    ///   `::__kairo_fn_of<&f, R(A...)>::get()`  a generic function's
    ///     instance named as a `fn` value (EmitIR::_fn_ref_adapter): `f`
    ///     where its function type is `R(A...)`, else a function of that
    ///     type that calls it, which is the case at an instance where the
    ///     `fn` type passes `T&&` and `f` keeps its parameter by value.
    priv fn _value_param_helpers(self, header: bool) {
        if self.written.has(HelperBlock::ValueParam) {
            return
        }

        self.written.set(HelperBlock::ValueParam)
        var at = self._tu_at()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::value_param_helpers_guard(),
            )

            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::value_param_helpers_guard(),
            )
        }

        var dm = "::" + LowerTargets::dm_trait()
        var vf = "::" + LowerTargets::value_form_trait()
        var vp = LowerTargets::value_param()
        var ps = LowerTargets::value_pass()
        var pc = LowerTargets::value_param_guard()
        // A header is read at its host's language level: a destructor is
        // `constexpr` from C++20 on, and `::__kairo_fn_of`, which only
        // Kairo's own bodies name, needs a requires-expression.
        var cx = "constexpr "
        if header {
            cx = LowerTargets::constexpr_dtor() + " "
            self._cg->out()->directive(at, "#if __cplusplus >= 202002L")
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::constexpr_dtor() + " constexpr",
            )

            self._cg->out()->directive(at, "#else")
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::constexpr_dtor(),
            )

            self._cg->out()->directive(at, "#endif")
        }

        self._cg->out()->spell(
            at,
            "template <class T> union " + ps + "_dm { T v; char none; " + cx + "~" + ps + "_dm() {} constexpr operator T&&() && noexcept { return static_cast<T&&>(v); } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <bool B, class T> struct " + vp + "_ { using t = T; using a = T; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + vp + "_<true, T> { using t = T&&; using a = " + ps + "_dm<T>; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> using " + vp + " = typename " + vp + "_<(" + dm + "<T> && !" + vf + "<T>), T>::t;",
        )

        // A deducing overload's copy (Speller::deducing_overloads): its
        // constraint names this, so the overload's own line has no braces
        // and a header layout still reads it as a prototype. A requires-
        // expression, not __is_constructible: clang reports a deleted copy
        // inside that trait as an error of its own.
        if header {
            self._cg->out()->directive(at, "#if __cplusplus >= 202002L")
        }

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> inline constexpr bool " + LowerTargets::copyable_trait() + " = requires (T& c) { static_cast<T>(c); };",
        )

        if header {
            self._cg->out()->directive(at, "#endif")
        }

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> using " + ps + " = typename " + vp + "_<(" + dm + "<T> && !" + vf + "<T>), T>::a;",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + pc + " { T* p; bool live; " + cx + "~" + pc + "() { if (live) { T __d(static_cast<T&&>(*p)); } } };",
        )

        self._cg->out()->brk()
        var fo = LowerTargets::fn_value_of()
        if header {
            self._cg->out()->directive(at, "#if __cplusplus >= 202002L")
        }

        self._cg->out()->spell(
            at,
            "template <auto F, class S> struct " + fo + ";",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <auto F, class R, class... A> struct " + fo + "<F, R(A...)> { static R call(A... a) { return F(static_cast<A&&>(a)...); } static constexpr auto get() noexcept -> R (*)(A...) { if constexpr (requires { static_cast<R (*)(A...)>(F); }) { return static_cast<R (*)(A...)>(F); } else { return &call; } } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <auto F, class R, class... A> struct " + fo + "<F, R(A...) noexcept> { static R call(A... a) noexcept { return F(static_cast<A&&>(a)...); } static constexpr auto get() noexcept -> R (*)(A...) noexcept { if constexpr (requires { static_cast<R (*)(A...) noexcept>(F); }) { return static_cast<R (*)(A...) noexcept>(F); } else { return &call; } } };",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// Union storage for a local whose destructor is not C++'s to run
    /// (Compiler/Spec/Lowering.md#union-storage-locals). `__kairo_ul<T>` has
    /// no constructor, so it is an aggregate and `__kairo_ul<T> s{e}`
    /// copy-initializes `v` from `e` exactly as `T x = e` would, a prvalue
    /// built in place; its destructor does nothing. `__end()` runs the
    /// object's destructor (`x.finally()`); `__kairo_ulf<T>` adds the
    /// `live` flag its `__end()` clears and its `__drop` tests. The cleanup
    /// attribute runs `__kairo_ul_run` on the `__kairo_ulh` declared after
    /// the object, so it is armed only once the object is built: clang
    /// accepts no template (it never instantiates one named there) and no
    /// qualified name as a cleanup function, so the one function it names
    /// calls the type's `__drop` through the hook.
    priv fn _union_local_helpers(self, header: bool) {
        if self.written.has(HelperBlock::UnionLocal) {
            return
        }

        self.written.set(HelperBlock::UnionLocal)
        var at = self._tu_at()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::union_local_guard(),
            )

            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::union_local_guard(),
            )
        }

        var ul = LowerTargets::union_local()
        var uf = LowerTargets::union_local_flagged()
        var uh = LowerTargets::union_local_hook()
        var ob = LowerTargets::union_local_obj()
        var en = LowerTargets::union_local_end()
        var dr = LowerTargets::union_local_drop()
        var kl = LowerTargets::union_local_kill()
        var pt = LowerTargets::union_local_place()
        var ds = LowerTargets::union_local_destroy()
        // The destroy takes an array as well (a generic body's T may be
        // one): elements last to first, as C++ destroys an array.
        self._cg->out()->spell(
            at,
            "struct " + pt + " {}; inline void* operator new(decltype(sizeof(0)), void* p, " + pt + ") noexcept { return p; } inline void operator delete(void*, void*, " + pt + ") noexcept {} " + "template <class T> inline void " + ds + "(T& x) noexcept { x.~T(); } template <class T, decltype(sizeof(0)) N> inline void " + ds + "(T (&a)[N]) noexcept { for (decltype(sizeof(0)) i = N; i > 0; --i) { " + ds + "(a[i - 1]); } }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> union " + ul + " { T " + ob + "; char " + LowerTargets::union_local_none() + "; ~" + ul + "() {} void " + en + "() noexcept { " + ds + "(" + ob + "); } static void " + dr + "(void* p) noexcept { " + ds + "(static_cast<" + ul + "*>(p)->" + ob + "); } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + uf + " { " + ul + "<T> s; bool live; void " + en + "() noexcept { live = false; " + ds + "(s." + ob + "); } void " + kl + "() noexcept { if (live) { live = false; " + ds + "(s." + ob + "); } } static void " + dr + "(void* p) noexcept { static_cast<" + uf + "*>(p)->" + kl + "(); } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "struct " + uh + " { void* p; void (*d)(void*) noexcept; }; inline void " + LowerTargets::union_local_run() + "(" + uh + "* h) noexcept { h->d(h->p); }",
        )

        self._cg->out()->brk()
        // Storage built field by field (Expressions::raw_ordered). The
        // constructors build nothing: `{.__none = 0}` would have the
        // backend clear the whole object first, and `live` is written
        // once the build is over, before anything reads it. A part's
        // guard is a temporary of the build's full-expression that
        // destroys the part only while the part's flag is set; the build
        // clears every flag once the value is whole, so the guards end
        // with nothing to do and the value is its owner's: a local's own
        // hook, or the hold (`__kairo_urh`) of a borrowed temporary, which
        // ends it with the full-expression it is made in.
        var ur = LowerTargets::union_local_raw()
        var rf = LowerTargets::union_local_raw_flagged()
        var rg = LowerTargets::raw_part_guard()
        var rz = LowerTargets::raw_part_zero()
        self._cg->out()->spell(
            at,
            "template <class T> union " + ur + " { T " + ob + "; char " + LowerTargets::union_local_none() + "; " + ur + "() noexcept {} ~" + ur + "() {} void " + en + "() noexcept { " + ds + "(" + ob + "); } static void " + dr + "(void* p) noexcept { " + ds + "(static_cast<" + ur + "*>(p)->" + ob + "); } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + rf + " { " + ur + "<T> s; bool live; " + rf + "() noexcept {} void " + en + "() noexcept { live = false; " + ds + "(s." + ob + "); } void " + kl + "() noexcept { if (live) { live = false; " + ds + "(s." + ob + "); } } static void " + dr + "(void* p) noexcept { static_cast<" + rf + "*>(p)->" + kl + "(); } };",
        )

        self._cg->out()->brk()
        // A check stands in the helper that the lowered code calls: clang reports
        // the one of a helper called by another helper at that helper's text
        var says = ", \"" + LowerTargets::other_type_text()
        var use_ = ". In a statement of its own, pass the value alone to a generic function that takes 'const x: U' and infers U, and use it there\"); "
        var is_t = "static_assert(__is_same(V, T) || (__is_pointer(V) && __is_pointer(T) && __is_same(__remove_cv(__remove_pointer(V)), __remove_cv(__remove_pointer(T))))" + says + "another type than the generic body was checked with" + use_
        self._cg->out()->spell(
            at,
            "template <class T, class V> __attribute__((always_inline)) constexpr void " + LowerTargets::same_type() + "(V*) noexcept { " + is_t + "} template <class T, class F, class A> __attribute__((always_inline)) constexpr auto " + LowerTargets::same_result() + "(F&& f, A&& a) { using V = decltype(f(static_cast<A&&>(a))); " + is_t + "return f(static_cast<A&&>(a)); }",
        )

        self._cg->out()->brk()
        // Room for the value of an instance whose type the body does not name:
        // built by `new auto`, so its own type says how it ends
        var uk = LowerTargets::union_local_instance()
        var held = "(V* x) noexcept { static_assert(sizeof(V) <= sizeof(S) && alignof(V) <= alignof(S)" + says + "a type that the generic body has no room to keep: over 128 bytes, or of more than 16-byte alignment" + use_ + "d = [](void* p) noexcept { ::" + ds + "(*static_cast<V*>(p)); }; live = true; return "
        self._cg->out()->spell(
            at,
            "template <class T> struct " + uk + " { struct alignas(16) alignas(T) S { union { T " + ob + "; char " + LowerTargets::union_local_none() + "; char __room[128]; }; S() noexcept {} ~S() {} } s; bool live; void (*d)(void*) noexcept; " + uk + "() noexcept {} template <class V> V& " + LowerTargets::union_local_kept() + held + "*x; } template <class V> V&& " + LowerTargets::union_local_taken() + held + "static_cast<V&&>(*x); } void " + kl + "() noexcept { if (live) { live = false; d(&s); } } static void " + dr + "(void* p) noexcept { static_cast<" + uk + "*>(p)->" + kl + "(); } };",
        )

        self._cg->out()->brk()
        var uo = LowerTargets::union_local_outer()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + uo + "_s { using t = " + rf + "<T>; }; template <class T> struct " + uo + "_s<" + uk + "<T>> { using t = " + uk + "<T>; }; template <class... T> struct " + uo + " { void " + kl + "() noexcept {} }; template <class T, class... R> struct " + uo + "<T, R...> { typename " + uo + "_s<T>::t s; " + uo + "<R...> r; " + uo + "() noexcept { s.live = false; } void " + kl + "() noexcept { r." + kl + "(); s." + kl + "(); } ~" + uo + "() { " + kl + "(); } };",
        )

        self._cg->out()->brk()
        // A global built field by field (LowerTargets::union_global): the
        // build runs as the storage's dynamic initialization, and the
        // destructor C++ registers once that is done ends the object.
        var ug = LowerTargets::union_global()
        self._cg->out()->spell(
            at,
            "template <class T> union " + ug + " { T " + ob + "; char " + LowerTargets::union_local_none() + "; " + ug + "(void (*b)(T&)) { b(" + ob + "); } ~" + ug + "() { " + ds + "(" + ob + "); } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "struct " + rg + " { void* p; void (*d)(void*) noexcept; const bool* live; ~" + rg + "() { if (*live) { d(p); } } }; template <class T> inline void " + LowerTargets::raw_part_drop() + "(void* p) noexcept { " + ds + "(*static_cast<T*>(p)); } template <class T> struct " + LowerTargets::raw_hold() + " { T* p; ~" + LowerTargets::raw_hold() + "() { " + ds + "(*p); } T& get() const noexcept { return *p; } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> inline void " + rz + "(T& x) noexcept { ::new (const_cast<void*>(static_cast<const volatile void*>(" + LowerTargets::address_of(
                "x",
            ) + ")), " + pt + "{}) T(); } template <class T, decltype(sizeof(0)) N> inline void " + rz + "(T (&a)[N]) noexcept { for (decltype(sizeof(0)) i = 0; i < N; ++i) { " + rz + "(a[i]); } } template <class T, decltype(sizeof(0)) N> inline void " + LowerTargets::raw_part_zero_from() + "(T (&a)[N], decltype(sizeof(0)) from) noexcept { for (decltype(sizeof(0)) i = from; i < N; ++i) { " + rz + "(a[i]); } } template <class T> inline T& " + LowerTargets::raw_part_mut() + "(const T& x) noexcept { return const_cast<T&>(x); }",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// `__kairo_fwd<R, A>(s)` (Compiler/Spec/Panic.md#preamble-helpers): the panic result `s` as the
    /// result R, whose set holds every type `s` can hold here (an error
    /// only, unless A). The same type: moved. The same size and payload
    /// offset, both trivially copied: the bytes, tag and site word and all
    /// (the payload sits at one offset in both, and an error's tag is its
    /// type id in every set). Otherwise one case per element of `s`'s set
    /// (`__kairo_fwd_k`), testing the tag and moving the payload into R's
    /// element of the same type (`__kairo_pidx`), the site word copied. An
    /// element R does not hold is never the tag here, so it gets no case.
    /// Generic over the record (`P<T, E...>`), so no name of the lang item
    /// is spelled; its members are, read off `en`.
    priv fn _fwd_helpers(self, en: *Declarations::EnumDecl) {
        var at  = self._tu_at()
        var u   = builtin_info(BuiltinKind::U32)->cxx.copy()
        var nx  = self._adt_noexcept()
        var vt  = "::" + LowerTargets::adt_variant_tag()
        var fw  = LowerTargets::panic_fwd()
        var fk  = LowerTargets::panic_fwd_step()
        var px  = LowerTargets::panic_elem_index()
        var tag = LowerTargets::adt_tag_field()
        var tt  = LowerTargets::adt_tag_type()
        var off = LowerTargets::adt_payload_offset()
        var tid = "::" + LowerTargets::type_id()
        var nv  = "::" + LowerTargets::void_unit()
        var get = LowerTargets::adt_pack_get()
        if en->adt_site_field == &null {
            self._ice(
                self._at(en),
                "InterfaceEmitter: the Panic lang item without its site slot; EnumLayoutLowering::_knobs sets it",
            )
        }

        var site = self._spell->leaf(en->adt_site_field)
        var ok:     *Declarations::EnumVariantDecl? = null
        var err:    *Declarations::EnumVariantDecl? = null
        var errpos: usize                           = 0
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v->is_pack_expansion {
                err    = v
                errpos = i
            } else if ok == &null {
                ok = v
            }
        }

        if ok == &null || err == &null || ok->adt_member == &null || err->adt_member == &null {
            self._ice(
                self._at(en),
                "InterfaceEmitter: the Panic lang item without its Ok and pack Err variants; lang_item.k pins the shape",
            )
        }

        var okn  = self._spell->leaf(ok)
        var okm  = self._spell->leaf(unwrap!(ok)->adt_member)
        var okf  = self._spell->leaf(unwrap!(ok)->payload[0])
        var okt  = LowerTargets::adt_payload_type(okn)
        var erm  = self._spell->leaf(unwrap!(err)->adt_member)
        var erf  = self._spell->leaf(unwrap!(err)->payload[0])
        var ert  = LowerTargets::adt_payload_type(self._spell->leaf(err))
        var npos = "static_cast<" + u + ">(-1)"
        var tp   = "template <class, class...> class P"

        self._cg->out()->spell(
            at,
            "template <class X, " + tp + ", class U, class... F> constexpr " + u + " " + px + "(P<U, F...>*) noexcept { " + u + " k = 0, i = " + npos + "; ((__is_same(X, F) ? (void)(i = k) : (void)0, ++k), ...); return i; }",
        )

        self._cg->out()->brk()
        // One element: built into R's element of its type when the tag is
        // its id (the last element is the tag without a test).
        self._cg->out()->spell(
            at,
            "template <class R, " + u + " K, " + tp + ", class T, class... E> R " + fk + "(P<T, E...>& s)" + nx + " { " + "using X = " + LowerTargets::clang_pack_element() + "<K, E...>; " + "constexpr " + u + " J = " + px + "<X>(static_cast<R*>(nullptr)); " + "if constexpr (J == " + npos + ") { if constexpr (K + 1 < sizeof...(E)) { return " + fk + "<R, K + 1>(s); } else { " + LowerTargets::clang_unreachable() + "(); } } " + "else { if constexpr (K + 1 < sizeof...(E)) { if (static_cast<" + u + ">(s." + tag + ") != " + tid + "<X>) { return " + fk + "<R, K + 1>(s); } } " + "return R(" + vt + "<" + f"{errpos}" + ">{}, " + vt + "<J>{}, s." + site + ", [&]()" + nx + " -> typename R::template " + ert + "<X> { " + "return { static_cast<X&&>(s." + erm + ".template " + get + "<K>()." + erf + ") }; }); } }",
        )

        self._cg->out()->brk()
        var bits = "(sizeof(R) == sizeof(S) && R::" + off + " == S::" + off + " && __is_trivially_copyable(R) && __is_trivially_copyable(S)" + " && (!A || __is_same(" + nv + "<T>, decltype(static_cast<R*>(nullptr)->" + okm + "." + okf + "))))"
        self._cg->out()->spell(
            at,
            "template <class R, bool A, " + tp + ", class T, class... E> R " + fw + "(P<T, E...>& s)" + nx + " { " + "using S = P<T, E...>; " + "if constexpr (__is_same(R, S)) { return static_cast<S&&>(s); } " + "else if constexpr " + bits + " { return " + LowerTargets::clang_bit_cast() + "(R, s); } " + "else { if constexpr (A) { if (s." + tag + " == S::" + tt + "::" + okn + ") { return R(" + vt + "<0>{}, [&]()" + nx + " -> typename R::" + okt + " { " + "return { static_cast<" + nv + "<T>&&>(s." + okm + "." + okf + ") }; }); } } " + "if constexpr (sizeof...(E) == 0) { " + LowerTargets::clang_unreachable() + "(); } else { return " + fk + "<R, 0>(s); } } }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class R, bool A, " + tp + ", class T, class... E> R " + fw + "(P<T, E...>&& s)" + nx + " { return " + fw + "<R, A>(s); }",
        )

        self._cg->out()->brk()
        // A `fn` value converted to a `fn` type whose set is wider
        // (conversion by subset): the call's result as R: a panic result
        // forwarded whole, a plain value (or nothing) as Ok. `F&&`: a
        // witness forwarding to a structural conformer passes a
        // temporary lambda; the wrapper's held value is an lvalue.
        var pc = LowerTargets::panic_call_as()
        self._cg->out()->spell(
            at,
            "template <class R, class F, class... A> constexpr R " + pc + "(F&& f, A&&... a)" + nx + " { " + "using V = decltype(f(static_cast<A&&>(a)...)); " + "if constexpr (requires { V::" + off + "; } && requires (V& v) { v." + site + "; }) { return " + fw + "<R, true>(f(static_cast<A&&>(a)...)); } " + "else if constexpr (__is_same(V, void)) { f(static_cast<A&&>(a)...); return R(" + vt + "<0>{}, [&]()" + nx + " -> typename R::" + okt + " { return {}; }); } " + "else { return R(" + vt + "<0>{}, [&]()" + nx + " -> typename R::" + okt + " { return { f(static_cast<A&&>(a)...) }; }); } }",
        )

        self._cg->out()->brk()
    }

    /// `struct __kairo_panic_site`, the record of the panic site table, once
    /// per C++ TU (a header guards it).
    priv fn _site_type(self, header: bool) {
        if self.written.has(HelperBlock::SiteType) {
            return
        }

        var u = builtin_info(BuiltinKind::U32)->cxx.copy()
        if header {
            self._cg->out()->directive(
                self._tu_at(),
                "#ifndef " + LowerTargets::panic_site_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                self._tu_at(),
                "#define " + LowerTargets::panic_site_guard(),
            )
        }

        var at = self._tu_at()
        var st = "::" + LowerTargets::panic_site_type()
        self._cg->out()->spell(
            at,
            "struct " + LowerTargets::panic_site_type() + " { " + u + " id; " + u + " line; " + u + " col; const char* file; };",
        )

        // The link unit's table bounds. ELF and wasm: the linker's
        // __start_/__stop_, weak so a program with no site links. Mach-O:
        // section$start/end. Unresolved: no target read yet (a hand-built
        // invocation), taken as ELF. COFF: marker records. Any other format
        // has no bounds: no site is ever found, and nothing is registered.
        var fmt = self._site_format()
        var b0  = "nullptr"
        var b1  = "nullptr"
        if fmt == ObjectFormat::Elf
            || fmt == ObjectFormat::Wasm
            || fmt == ObjectFormat::Unresolved {
            b0 = LowerTargets::panic_sites_start()
            b1 = LowerTargets::panic_sites_stop()
            self._cg->out()->spell(
                at,
                "extern \"C\" { [[gnu::weak]] extern const " + st + " " + b0 + "[]; [[gnu::weak]] extern const " + st + " " + b1 + "[]; }",
            )
        } else if fmt == ObjectFormat::MachO {
            b0 = LowerTargets::panic_sites_begin_sym()
            b1 = LowerTargets::panic_sites_end_sym()
            self._cg->out()->spell(
                at,
                "extern const " + st + " " + b0 + "[] __asm(\"" + LowerTargets::panic_sites_start_macho() + "\");",
            )

            self._cg->out()->spell(
                at,
                "extern const " + st + " " + b1 + "[] __asm(\"" + LowerTargets::panic_sites_stop_macho() + "\");",
            )
        } else if fmt == ObjectFormat::Coff {
            // No linker-defined bounds: a marker record at each end of the
            // grouped section (LowerTargets::panic_sites_section_coff). Inline,
            // so every TU's copy folds to one; the table is what lies between.
            var ma = LowerTargets::panic_sites_first_marker()
            var mz = LowerTargets::panic_sites_last_marker()
            b0 = "(" + LowerTargets::address_of("::" + ma) + " + 1)"
            b1 = LowerTargets::address_of("::" + mz)
            self._cg->out()->spell(
                at,
                "[[gnu::used, gnu::section(\".kpsite$a\")]] inline const " + st + " " + ma + " = { 0u, 0u, 0u, nullptr }; " + "[[gnu::used, gnu::section(\".kpsite$z\")]] inline const " + st + " " + mz + " = { 0u, 0u, 0u, nullptr };",
            )
        }

        // This link unit's table and the runtime's four functions on it
        // (LowerTargets::panic_site_range_type).
        var vh = if (self._site_registers()) => ("[[gnu::visibility(\"hidden\")]] ") else => ""
        var rt = LowerTargets::panic_site_range_type()
        var r  = "::" + rt
        var z  = LowerTargets::cxx_size_t()
        var s = "struct " + rt + " { const " + st + "* first; const " + st + "* last; " + r + "* next; int state; }; "
        // In the block for its name, one spelling in every target's symbol
        // table: MSVC mangles a C++ variable.
        s += "extern \"C\" { " + vh + "inline " + r + " " + LowerTargets::panic_site_own_range() + " = { " + b0 + ", " + b1 + ", nullptr, 0 }; "
        s += "void " + LowerTargets::rt_sites_register() + "(" + r + "* own) noexcept; "
        s += "void " + LowerTargets::rt_sites_unregister() + "(" + r + "* own) noexcept; "
        s += "bool " + LowerTargets::rt_sites_find() + "(" + r + "* own, " + u + " id, " + st + "* out) noexcept; "
        s += z.copy() + " " + LowerTargets::rt_sites_text() + "(" + r + "* own, " + u + " id, char* out, " + z + " cap) noexcept; }"
        self._cg->out()->spell(at, s)
        // Not in the interface PCH's stream: the pair is static and `used`,
        // so every TU loading the PCH would get a constructor and a
        // destructor, sites or not. A TU under the PCH that has sites writes
        // it itself (InterfaceEmitter::run).
        if !self.pch_stream {
            self._site_link_hooks()
        }

        if header {
            self._cg->out()->directive(self._tu_at(), "#endif")
        }

        self.written.set(HelperBlock::SiteType)
    }

    /// The object format the panic site table's bounds are spelled for;
    /// Unresolved (no target read yet, a hand-built invocation) is taken as
    /// ELF.
    priv fn _site_format(self) -> ObjectFormat {
        var *ci = self._cg->ctx->ci
        if !is_null_addr(ci) {
            return ci->target.object_format_kind
        }

        return ObjectFormat::Unresolved
    }

    /// Whether the link unit registers its table with the runtime: only a
    /// format with table bounds (_site_type) has one.
    priv fn _site_registers(self) -> bool {
        var fmt = self._site_format()
        return fmt == ObjectFormat::Elf
            || fmt == ObjectFormat::Wasm
            || fmt == ObjectFormat::Unresolved
            || fmt == ObjectFormat::MachO
            || fmt == ObjectFormat::Coff
    }

    /// The address of this link unit's table. Not `&`: a header of the program
    /// may declare an `operator&` that takes any class
    priv fn _own_sites(self) -> string {
        return LowerTargets::address_of(
            "::" + LowerTargets::panic_site_own_range(),
        )
    }

    /// The constructor that registers this link unit's table at load and the
    /// destructor that unregisters it at unload, once per C++ TU that has the
    /// table (_site_type). Every TU's copy passes the one table, which the
    /// runtime lists once. A freestanding image, and any image for a target
    /// with no OS, is one link unit that no loader loads or unloads: the first
    /// lookup lists its table, and 16-bit code has 64 KiB for all its code.
    priv fn _site_link_hooks(self) {
        if self.written.has(HelperBlock::SiteLink) {
            return
        }

        self.written.set(HelperBlock::SiteLink)
        // A line file's hooks are its companion's: the line object and a
        // keyed companion run nothing at load (EmitOptions::line_role).
        var role = self._cg->opts.line_role
        if !self._site_registers()
            || self._cg->opts.freestanding
            || self._cg->opts.no_os
            || role == LINE_OBJECT
            || role == LINE_KEYED {
            return
        }

        var own = self._own_sites()
        self._cg->out()->spell(
            self._tu_at(),
            "[[gnu::constructor, gnu::used]] static void " + LowerTargets::panic_sites_ctor() + "() noexcept { ::" + LowerTargets::rt_sites_register() + "(" + own + "); } " + "[[gnu::destructor, gnu::used]] static void " + LowerTargets::panic_sites_dtor() + "() noexcept { ::" + LowerTargets::rt_sites_unregister() + "(" + own + "); }",
        )
    }

    /// The C++ view of a panic result (Compiler/Spec/Panic.md#the-c-view): what a C++ caller of
    /// a panicking Kairo function gets, as free templates in `::builtin`
    /// (class text must be one text everywhere, so nothing is a member).
    ///
    ///   type_id<E>, panic_set<P> (value_type, types, size, payload_offset:
    ///   ONE partial specialization over the lang item, as `__kairo_fwd` is
    ///   one template, never a specialization per instance), ok, value,
    ///   is<E>, error<E>, site: all `noexcept`, no exception needed;
    ///
    ///   panic_error_base (a std::exception), panic_error<E> (its `error`),
    ///   value_or_throw: only where the C++ compiles with exceptions: a
    ///   header under `#if __cpp_exceptions`, a kcc include when its host
    ///   has them (cxx_exceptions). clang rejects a `throw` at a template's
    ///   definition, not its use, so the half is left out, not guarded.
    ///
    /// error<E> reads E's element the way `__kairo_fwd_k` does
    /// (`__kairo_pidx`, `__kairo_get<K>`), never at a byte offset. site()
    /// and what() ask the runtime (Lib/rt/panic_sites.c), which searches the
    /// tables of every loaded link unit; one id at two places is printed
    /// whole, ` | `-separated. what() is built ONCE, when the exception is
    /// constructed, into a reference-counted buffer the copies share.
    priv fn _panic_api(self, en: *Declarations::EnumDecl, header: bool) {
        var at = self._tu_at()
        var u = builtin_info(BuiltinKind::U32)->cxx.copy()
        var sz = "decltype(sizeof(0))"
        var st = "::" + LowerTargets::panic_site_type()
        var pn  = self._spell->qual_name(en)
        var pt  = pn + "<T, E...>"
        var tag = LowerTargets::adt_tag_field()
        var tt  = LowerTargets::adt_tag_type()
        var get = LowerTargets::adt_pack_get()
        var px = "::" + LowerTargets::panic_elem_index()
        var tid = "::" + LowerTargets::type_id()
        var npos                                 = "static_cast<" + u + ">(-1)"
        var ok:  *Declarations::EnumVariantDecl? = null
        var err: *Declarations::EnumVariantDecl? = null
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v->is_pack_expansion {
                err = v
            } else if ok == &null {
                ok = v
            }
        }

        if ok == &null
            || err == &null
            || ok->adt_member == &null
            || err->adt_member == &null
            || en->adt_site_field == &null {
            self._ice(
                self._at(en),
                "InterfaceEmitter: the Panic lang item without its Ok, pack Err and site; lang_item.k pins the shape",
            )
        }

        var site = self._spell->leaf(en->adt_site_field)
        var okn  = self._spell->leaf(ok)
        var okv = self._spell->leaf(unwrap!(ok)->adt_member) + "." + self._spell->leaf(
            unwrap!(ok)->payload[0],
        )

        var erm = self._spell->leaf(unwrap!(err)->adt_member)
        var erf = self._spell->leaf(unwrap!(err)->payload[0])
        var api = LowerTargets::panic_api_ns()
        var im  = LowerTargets::panic_api_impl()
        var ss  = "::" + api + "::" + LowerTargets::panic_api_source_site()
        var own = self._own_sites()

        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::panic_api_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::panic_api_guard(),
            )
        }

        // The record type, the bounds and the runtime's functions.
        self._site_type(header)
        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class E> struct " + LowerTargets::panic_msg_trait() + ";",
        )

        self._cg->out()->brk()

        var cnt = "unsigned long"
        var s   = "namespace " + api + " { "
        s += "template <class E> inline constexpr " + u + " " + LowerTargets::panic_api_type_id() + " = " + tid + "<E>; "
        s += "template <class... E> struct " + LowerTargets::panic_api_types() + " {}; "
        s += "template <class P> struct " + LowerTargets::panic_api_set() + "; "
        s += "template <class T, class... E> struct " + LowerTargets::panic_api_set() + "<" + pt + "> { using value_type = T; using types = ::" + api + "::" + LowerTargets::panic_api_types() + "<E...>; " + "static constexpr " + u + " size = sizeof...(E); static constexpr " + u + " payload_offset = " + pt + "::" + LowerTargets::adt_payload_offset() + "; }; "
        s += "struct " + LowerTargets::panic_api_source_site() + " { const char* file; " + u + " line; " + u + " col; }; "
        // The record starts empty: the runtime leaves it alone for an id it
        // does not know. site() is inlined into its caller: a link keeps one
        // of two functions with one name, and an object of an older compiler
        // defines a site() that reads another list.
        s += "struct " + im + " { static " + ss + " site_at(" + u + " id) noexcept { " + st + " r = {0, 0, 0, nullptr}; ::" + LowerTargets::rt_sites_find() + "(" + own + ", id, " + LowerTargets::address_of(
            "r",
        ) + "); return " + ss + "{r.file, r.line, r.col}; } }; "
        s += "template <class T, class... E> bool " + LowerTargets::panic_api_ok() + "(const " + pt + "& p) noexcept { return p." + tag + " == " + pt + "::" + tt + "::" + okn + "; } "
        s += "template <class T, class... E> auto& " + LowerTargets::panic_api_value() + "(" + pt + "& p) noexcept { return p." + okv + "; } "
        s += "template <class T, class... E> const auto& " + LowerTargets::panic_api_value() + "(const " + pt + "& p) noexcept { return p." + okv + "; } "
        s += "template <class X, class T, class... E> bool " + LowerTargets::panic_api_is() + "(const " + pt + "& p) noexcept { " + "if constexpr (" + px + "<X>(static_cast<" + pt + "*>(nullptr)) == " + npos + ") { return false; } " + "else { return static_cast<" + u + ">(p." + tag + ") == " + tid + "<X>; } } "
        var nin = "static_assert(J != " + npos + ", \"::" + api + "::" + LowerTargets::panic_api_error() + "<E>: E is not in this panic set\"); "
        s += "template <class X, class T, class... E> X& " + LowerTargets::panic_api_error() + "(" + pt + "& p) noexcept { " + "constexpr " + u + " J = " + px + "<X>(static_cast<" + pt + "*>(nullptr)); " + nin + "return p." + erm + ".template " + get + "<J>()." + erf + "; } "
        s += "template <class X, class T, class... E> const X& " + LowerTargets::panic_api_error() + "(const " + pt + "& p) noexcept { " + "constexpr " + u + " J = " + px + "<X>(static_cast<" + pt + "*>(nullptr)); " + nin + "return p." + erm + ".template " + get + "<J>()." + erf + "; } "
        s += "template <class T, class... E> [[gnu::always_inline]] inline " + ss + " " + LowerTargets::panic_api_site() + "(const " + pt + "& p) noexcept { return " + im + "::site_at(p." + site + "); } "
        s += "}"
        self._cg->out()->spell(at, s)
        self._cg->out()->brk()

        // The throwing half.
        var throwing = header || self.cxx_exceptions
        if throwing {
            if header {
                self._cg->out()->directive(at, "#if __cpp_exceptions")
            }

            self._cg->out()->system_header(at, "exception")
            var eb  = LowerTargets::panic_api_error_base()
            var et  = LowerTargets::panic_api_error_type()
            var w   = LowerTargets::panic_api_text()
            var bld = LowerTargets::panic_api_build()
            var drp = LowerTargets::panic_api_drop()
            var th  = LowerTargets::panic_api_throw()
            var nm = "::" + LowerTargets::type_id_trait() + "<E>::" + LowerTargets::type_id_name()
            var tw = self._cg->tu != &null
                && !is_null_addr(unwrap!(self._cg->tu)->global_scope)
                && unwrap!(self._cg->tu)->global_scope->well_known()->two_word()
            // `m.data()`, `m.size()` on the message; on the two-word library
            // they are extension members, static members of string's scope
            // (`S::data(&m)`), named through a dependent alias so lookup waits
            // for the instance, by which time the scope is defined.
            var sd = "m." + LangMembers::string_data(tw) + "()"
            var sl = "m." + LangMembers::string_size(tw) + "()"
            var xs = if (tw) => (self._string_scope(LangMembers::string_data(tw))) else => ""
            var dp = "__kairo_dep"
            if !xs.is_empty() {
                var q = "::" + api + "::" + dp + "<E, " + xs + ">::type::"
                sd = q.copy() + LangMembers::string_data(tw) + "(" + LowerTargets::address_of(
                    "m",
                ) + ")"
                sl = q + LangMembers::string_size(tw) + "(" + LowerTargets::address_of(
                    "m",
                ) + ")"
            }

            // The base is default-built in the copy (std::exception holds
            // nothing).
            // The memory orders by value (relaxed 0, acq_rel 4): a kcc
            // include's tokens are past the preprocessor, so the
            // __ATOMIC_* macros would not expand.
            var t = "namespace " + api + " { "
            if !xs.is_empty() {
                t += "template <class D, class T> struct " + dp + " { using type = T; }; "
            }

            t += "struct " + eb + " : public " + LowerTargets::cxx_exception_base() + " { " + u + " type; " + u + " site; "
            t += eb.copy() + "(const " + eb + "& o) noexcept : type(o.type), site(o.site), " + w + "(o." + w + ") { if (" + w + ") { " + LowerTargets::clang_atomic_fetch_add() + "(" + w + ", 1, 0); } } "
            t += eb.copy() + "& operator=(const " + eb + "& o) noexcept { if (o." + w + ") { " + LowerTargets::clang_atomic_fetch_add() + "(o." + w + ", 1, 0); } " + drp + "(); type = o.type; site = o.site; " + w + " = o." + w + "; return *this; } "
            t += "~" + eb + "() override { " + drp + "(); } "
            t += "const char* what() const noexcept override { return " + w + " ? reinterpret_cast<const char*>(" + w + " + 1) : \"\"; } "
            t += "protected: " + eb + "(" + u + " t, " + u + " s) noexcept : type(t), site(s) {} "
            t += cnt.copy() + "* " + w + " = nullptr; "
            t += "void " + drp + "() noexcept { if (" + w + " && (" + LowerTargets::clang_atomic_sub_fetch() + "(" + w + ", 1, 4) == 0)) { " + LowerTargets::clang_free() + "(" + w + "); } " + w + " = nullptr; } "
            // "<m> [<name> at <site>]", or "<name> at <site>" with no message.
            // A library loaded or unloaded between the runtime's two answers
            // changes the second, so the text ends at the smaller length.
            t += "void " + bld + "(const unsigned char* m, " + sz + " ml, bool hm, const char* name) noexcept { "
            t += sz.copy() + " nl = 0; while (name[nl]) { ++nl; } "
            t += sz.copy() + " c = ::" + LowerTargets::rt_sites_text() + "(" + own + ", site, nullptr, 0); "
            t += w.copy() + " = static_cast<" + cnt + "*>(" + LowerTargets::clang_malloc() + "(sizeof(" + cnt + ") + (hm ? ml + 3 : 0) + nl + c + 1)); if (!" + w + ") { return; } *" + w + " = 1; char* o = reinterpret_cast<char*>(" + w + " + 1); "
            t += "if (hm) { for (" + sz + " i = 0; i < ml; ++i) { *o++ = static_cast<char>(m[i]); } *o++ = 32; *o++ = 91; } "
            t += "for (" + sz + " i = 0; i < nl; ++i) { *o++ = name[i]; } "
            t += sz.copy() + " k = ::" + LowerTargets::rt_sites_text() + "(" + own + ", site, o, c); o += k < c ? k : c; "
            t += "if (hm) { *o++ = 93; } *o = 0; } "
            t += "}; "
            t += "template <class E> struct " + et + " : public ::" + api + "::" + eb + " { E " + LowerTargets::panic_api_error() + "; "
            t += "template <class A> " + et + "(A&& e, " + u + " s) noexcept : " + eb + "(" + tid + "<E>, s), " + LowerTargets::panic_api_error() + "(static_cast<A&&>(e)) { " + "const E& x = this->" + LowerTargets::panic_api_error() + "; " + "if constexpr (requires (const E& y) { y." + LowerTargets::op_panic() + "(); }) { auto m = x." + LowerTargets::op_panic() + "(); this->" + bld + "(" + sd + ", " + sl + ", true, " + nm + "); } " + "else if constexpr (requires (const E& y) { ::" + LowerTargets::panic_msg_trait() + "<E>::" + LowerTargets::panic_msg_get() + "(y); }) { " + "auto m = ::" + LowerTargets::panic_msg_trait() + "<E>::" + LowerTargets::panic_msg_get() + "(x); this->" + bld + "(" + sd + ", " + sl + ", true, " + nm + "); } " + "else { this->" + bld + "(nullptr, 0, false, " + nm + "); } } }; "
            // The error the result holds, thrown as panic_error<X>: moved
            // out of an rvalue result, copied out of an lvalue one.
            t += "struct " + th + " { "
            t += "template <" + u + " K, bool M, class T, class... E> [[noreturn]] static void raise(" + pt + "& p) { using X = " + LowerTargets::clang_pack_element() + "<K, E...>; " + "if constexpr (K + 1 < sizeof...(E)) { if (static_cast<" + u + ">(p." + tag + ") != " + tid + "<X>) { raise<K + 1, M>(p); } } " + "if constexpr (M) { throw ::" + api + "::" + et + "<X>(static_cast<X&&>(p." + erm + ".template " + get + "<K>()." + erf + "), p." + site + "); } " + "else { throw ::" + api + "::" + et + "<X>(static_cast<const X&>(p." + erm + ".template " + get + "<K>()." + erf + "), p." + site + "); } } "
            t += "template <bool M, class T, class... E> static T value(" + pt + "& p) { " + "if (p." + tag + " != " + pt + "::" + tt + "::" + okn + ") { if constexpr (sizeof...(E) > 0) { raise<0, M>(p); } else { " + LowerTargets::clang_unreachable() + "(); } } " + "if constexpr (!__is_same(T, void)) { if constexpr (M) { return static_cast<T&&>(p." + okv + "); } else { return p." + okv + "; } } } "
            t += "}; "
            t += "template <class T, class... E> T " + LowerTargets::panic_api_value_or_throw() + "(" + pt + "&& p) { return " + th + "::template value<true>(p); } "
            t += "template <class T, class... E> T " + LowerTargets::panic_api_value_or_throw() + "(const " + pt + "& p) { return " + th + "::template value<false>(const_cast<" + pt + "&>(p)); } "
            t += "}"
            self._cg->out()->spell(at, t)
            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(at, "#endif")
            }
        }

        // A Panic instance is what a `: type` call must not return (EmitIR::_call):
        // the trait's one true case, after its primary.
        self._nopanic_helpers()
        self._cg->out()->spell(
            at,
            "template <class T, class... E> struct " + LowerTargets::nopanic_trait() + "<" + pt + "> { static constexpr bool value = true; };",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// `(::__kairo_nopanic(), t.f())` (LowerTargets::nopanic_call): a member
    /// call through a `<T: type>` parameter, whose callee only the instance
    /// knows. A panicking one would hand the duck body a panic result it
    /// cannot handle (its sites are SC116E), and a discarded
    /// one would drop the error. Operators on a `: type` operand and an
    /// unbound free call go the same way. The tag's `operator,`
    /// stops it at the instance and yields the value as it came: an lvalue
    /// stays one (T is `X&`), and an rvalue comes back BY VALUE (T is `X`),
    /// at the cost of one move: returned as `T&&`, a prvalue's temporary
    /// died with the wrapper's full-expression, and EmitIR binds operands
    /// with `auto&&` (_dep_binary), which then dangled. Elided, the move
    /// would need the site spelled twice (once in a decltype); a
    /// `void` call cannot bind `T&&` and takes the builtin comma, whose
    /// left operand is a call so it is no unused value. `__kairo_is_panic`
    /// is false but for a Panic instance (_panic_api specializes it). Once
    /// per C++ TU (a header: under its own guard): a duck body needs it whether or not
    /// its TU defines Panic.
    priv fn _nopanic_helpers(self) {
        if self.written.has(HelperBlock::Nopanic) {
            return
        }

        self.written.set(HelperBlock::Nopanic)
        var at     = self._tu_at()
        var tg     = LowerTargets::nopanic_tag()
        var ip     = LowerTargets::nopanic_trait()
        var header = self._plan->mode() == PlanMode::Header
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::nopanic_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::nopanic_guard(),
            )
        }

        self._cg->out()->spell(
            at,
            "template <class T> struct " + ip + " { static constexpr bool value = false; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T> struct " + ip + "<T&> : " + ip + "<T> {};",
        )

        self._cg->out()->spell(
            at,
            "template <class T> struct " + ip + "<T&&> : " + ip + "<T> {};",
        )

        self._cg->out()->spell(
            at,
            "template <class T> struct " + ip + "<const T> : " + ip + "<T> {};",
        )

        self._cg->out()->spell(at, "struct " + tg + " {};")
        self._cg->out()->spell(
            at,
            "constexpr " + tg + " " + LowerTargets::nopanic_call() + "() noexcept { return {}; }",
        )

        self._cg->out()->spell(
            at,
            "template <class T> constexpr void " + LowerTargets::nopanic_of() + "() noexcept { " + "static_assert(!" + ip + "<T>::value, \"a call through a '<T: type>' parameter that may panic is not yet supported (C++-checked generics)\"); }",
        )

        self._cg->out()->spell(
            at,
            "template <class T> constexpr T operator,(" + tg + ", T&& v) noexcept { " + "static_assert(!" + ip + "<T>::value, \"a call through a '<T: type>' parameter that may panic is not yet supported (C++-checked generics)\"); " + "return static_cast<T&&>(v); }",
        )

        // only for a panic result: any other takes the builtin comma, which
        // neither moves a `T&&` nor ends a prvalue's elision. SFINAE, not
        // `requires`: a header is plain C++17 too
        var uc = LowerTargets::nopanic_untyped_call()
        self._cg->out()->spell(at, "struct " + uc + "_t {};")
        self._cg->out()->spell(
            at,
            "constexpr " + uc + "_t " + uc + "() noexcept { return {}; }",
        )

        self._cg->out()->spell(
            at,
            "template <class T, char (*)[" + ip + "<T>::value ? 1 : -1] = nullptr> constexpr T operator,(" + uc + "_t, T&& v) noexcept { " + "static_assert(!" + ip + "<T>::value, \"this call may panic here, and nothing handles the error: Kairo has no type for its result or for the value it is called on; make the call that panics on a value with a type, as in 'var v: T = ...'\"); " + "return static_cast<T&&>(v); }",
        )

        // a header's own `operator,` for any left operand would take the tag:
        // a value it accepts comes back as it came, through this one. `_p`
        // asks as a class only that header's `operator,` can take
        self._cg->out()->spell(
            at,
            "struct " + uc + "_p {}; template <class T> T&& " + uc + "_v() noexcept; template <class T, class = void> struct " + uc + "_f { static constexpr bool value = false; }; template <class T> struct " + uc + "_f<T, decltype(void(operator,(" + uc + "_p(), " + uc + "_v<T>())))> { static constexpr bool value = true; };",
        )

        self._cg->out()->spell(
            at,
            "template <class T, char (*)[!" + ip + "<T>::value && " + uc + "_f<T>::value ? 1 : -1] = nullptr> constexpr T operator,(" + uc + "_t, T&& v) { return static_cast<T&&>(v); }",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// An extension's members that C++ would find by itself on a record's
    /// own: they live in a scope only Kairo can name, so each is reached
    /// through a trait specialized for its target, at global scope after
    /// the scope's definition.
    ///   `op panic` (Compiler/Spec/Panic.md#error-types)  `__kairo_pmsg<T>::get(e)`, what() reads it
    ///   `repr()`, `op as` (OperatorFacts::fmt_conv)    `__kairo_fmt_conv<T, R, K>::get(v)`, a
    ///                                                  generic body's f-string hole at each
    ///                                                  instance (LowerTargets::fmt_conv_trait)
    /// A generic target's member is a template, which no specialization of
    /// one type can name: left out (what() falls back to the type name, a
    /// generic hole prints the address).
    priv fn _scope_traits(self, sc: *ExtScope) {
        var repr = OperatorFacts::repr_name(self._cg->tu)
        for var i: usize = 0; i < sc->members.size(); ++i {
            var *m = sc->members[i]
            var pmsg = m->is_operator
                && m->op_token.size() == 1
                && m->op_token[0].kind == TokenKind::KwPanic
            var fk = OperatorFacts::fmt_conv(m, repr)
            if !pmsg && fk == 0 {
                continue
            }

            if self._spell->template_head(m).size() != 0 {
                continue
            }

            // The block's own target type, as the receiver is spelled: an
            // ADT enum's layout decl (sc->target) is not the enum, and
            // qual_name spells it `E::E`, which names a constructor. A
            // template's parameters are only counted, never spelled: an
            // imported C++ template's names are not in this file's table.
            // m is no template (above), so its block names one type, an
            // instance of a template target included: a fmt row takes it.
            // op panic keeps to targets that are no template.
            var ty = ""
            if sc->target_ty != &null {
                ty = self._spell->_type(sc->target_ty)
            } else if sc->target != &null
                && (!pmsg || Spell::Speller::template_params(sc->target).size() == 0) {
                ty = self._spell->_type(sc->exts[i]->target)
            }

            if ty.size() == 0 {
                continue
            }

            var at = self._at(m)
            if pmsg {
                var pm = LowerTargets::panic_msg_trait()
                // A template, so its body (which returns a `string`) is compiled
                // where it is used: the string may still be incomplete here.
                self._cg->out()->spell(
                    at,
                    "template <class E> struct " + pm + "; template <> struct " + pm + "<" + ty + "> { template <class X = " + ty + "> static auto " + LowerTargets::panic_msg_get() + "(const X& e) noexcept { return " + self._scope_qual(
                        sc,
                    ) + "::" + LowerTargets::op_panic() + "(e); } };",
                )
            } else if sc->target_ty == &null {
                // A record target only: a builtin's own put row comes first
                // in fmt_dyn, and several builtins share one C++ type (i64
                // and isize are both `long`), so their rows would collide.
                var key = ty + ", " + self._spell->declared_return(
                    m,
                ) + ", " + (if (fk == 1) => ("0") else => "1")
                if key in self._fmt_conv_seen {
                    continue
                }

                self._fmt_conv_seen.push(key.copy())
                // The receiver as an extension member takes it (Speller::
                // ext_receiver): a method's `self` by pointer, an operator's
                // by reference. The call is the return type, so a const
                // value meets a mutable `self` as no row, not a hard error
                // here: fmt_dyn asks again on a mutable value and fails the
                // instance.
                var recv = if (fk == 1) => (LowerTargets::address_of("v")) else => "v"
                var call = self._scope_qual(sc) + "::" + self._spell->leaf(m) + "(" + recv + ")"
                var fc = LowerTargets::fmt_conv_trait()
                self._cg->out()->spell(
                    at,
                    "template <class T, class R, int K> struct " + fc + "; template <> struct " + fc + "<" + key + "> { template <class V> static auto " + LowerTargets::fmt_conv_get() + "(V& v) -> decltype(" + call + ") { return " + call + "; } };",
                )
            }

            self._cg->out()->brk()
        }
    }

    /// Whether a plan entry defines the PanicYield lang item here: a header
    /// that does spells its handle through `__kairo_pset` without defining the
    /// Panic lang item.
    priv fn _panic_yield_defined(self) -> bool {
        var *gs = unwrap!(self._cg->tu)->global_scope
        if is_null_addr(gs) {
            return false
        }

        var *py? = gs->well_known()->get(WellKnownType::PanicYield)
        if py == &null {
            return false
        }

        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier == PlanTier::Definitions
                && e->scope == &null
                && e->witness == &null
                && e->eval_item == &null
                && self.defines(e)
                && DeclFacts::representative(e->decl) == DeclFacts::representative(
                    py,
                ) {
                return true
            }
        }

        return false
    }

    /// The Panic lang item, when a plan entry defines it here: an ADT with
    /// a lang item's layout knobs (as _needs_pack_union asks).
    priv fn _panic_enum_defined(self) -> *Declarations::EnumDecl? {
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Definitions
                || e->scope != &null
                || e->witness != &null
                || e->eval_item != &null {
                continue
            }

            if !self.defines(e) {
                continue
            }

            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(e->decl)
            if en != &null
                && en->is_adt
                && (en->adt_explicit_tags || en->adt_void_unit || en->adt_payload_offset != &null) {
                return en
            }
        }

        return &null
    }

    /// The niche trait, written once per TU (guarded in a header): count 0
    /// for anything without one, a pointer's null, and an ADT record's own
    /// answer (`__kairo_niche_count`, its `(__kairo_np, i)` constructor and
    /// `__kairo_niche_test`). A plain enum's is specialized after it
    /// (_enum_niche_trait). EnumLayoutQuery::niche_of is the same table.
    /// `bool` counts none, a C++ `bool` holding no pattern; a niche-filled
    /// record over one stores a byte and takes its patterns from
    /// `__kairo_bool_niche` (_niche_record).
    priv fn _niche_helpers(self, header: bool) {
        var at = self._tu_at()
        var w  = builtin_info(BuiltinKind::U64)->cxx.copy()
        var nt = LowerTargets::niche_trait()
        var c  = LowerTargets::niche_trait_count()
        var pt = LowerTargets::niche_trait_pattern()
        var ts = LowerTargets::niche_trait_test()
        var np = LowerTargets::niche_ctor_tag()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::niche_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::niche_guard(),
            )
        }

        self._cg->out()->spell(
            at,
            "struct " + np + " { explicit " + np + "() = default; };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + nt + " { static constexpr " + w + " " + c + " = 0; };",
        )

        // A `const` type argument holds the patterns of the type, as Sema counts it.
        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + nt + "<const T> : " + nt + "<T> {};",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> struct " + nt + "<T*> { static constexpr " + w + " " + c + " = 1; static constexpr T* " + pt + "(" + w + ") noexcept { return nullptr; } static constexpr bool " + ts + "(T* const& v, " + w + ") noexcept { return v == nullptr; } };",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class T> requires requires { T::" + LowerTargets::niche_count() + "; } struct " + nt + "<T> { static constexpr " + w + " " + c + " = T::" + LowerTargets::niche_count() + "; static constexpr T " + pt + "(" + w + " i) noexcept { return T(::" + np + "{}, i); } " + "static constexpr bool " + ts + "(const T& v, " + w + " i) noexcept { return T::" + LowerTargets::niche_test() + "(v, i); } };",
        )

        self._cg->out()->brk()
        var oct  = builtin_info(BuiltinKind::U8)->cxx.copy()
        var past = "static_cast<" + oct + ">(2 + i)"
        self._cg->out()->spell(
            at,
            "struct " + LowerTargets::bool_niche() + " { static constexpr " + w + " " + c + " = " + f"{niche_bool_count()}" + "; static constexpr " + oct + " " + pt + "(" + w + " i) noexcept { return " + past + "; } static constexpr bool " + ts + "(" + oct + " v, " + w + " i) noexcept { return v == " + past + "; } };",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// An enum is defined here, at any depth: a plain one with a niche
    /// trait, or any ADT. A header skips what it includes, as run() does.
    priv fn _needs_niche_helpers(self) -> bool {
        return self._defines_any(
            fn (d: *Decl?) -> bool {
                var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
                return en != &null && (en->is_adt || enum_has_niche_trait(en))
            },
            true,
        )
    }

    /// An ADT with a pack-expanded variant is defined here (as
    /// _needs_niche_helpers asks).
    priv fn _needs_pack_union(self) -> bool {
        return self._defines_any(
            fn (d: *Decl?) -> bool {
                var *en? = dyn_cast_if_present<Declarations::EnumDecl>(d)
                return en != &null && en->is_adt && DeclFacts::adt_pack_variant(en) != &null
            },
            true,
        )
    }

    /// The qualified extension scope of the String lang record that
    /// declares member `name`, when this plan carries it, else "".
    priv fn _string_scope(self, const name: string) -> string {
        var *gs = unwrap!(self._cg->tu)->global_scope
        if is_null_addr(gs) {
            return ""
        }

        var *sd? = gs->well_known()->get(WellKnownType::String)
        if sd == &null {
            return ""
        }

        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *x? = self._plan->entries[i].scope
            if x == &null || x->target != Spell::Speller::rep(sd) {
                continue
            }

            for var k: usize = 0; k < x->members.size(); ++k {
                if DeclFacts::decl_name(unsafe (x->members[k] as *Decl)) == name {
                    return "::" + self._spell->ns_join(x->ns) + "::" + x->name
                }
            }
        }

        return ""
    }
}
