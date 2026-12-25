// The deferred-value helpers as a header without named values carries them.
#ifndef __KAIRO_LATER
#define __KAIRO_LATER
template <class F> struct __kairo_later { F f; constexpr explicit __kairo_later(F g) noexcept : f(static_cast<F&&>(g)) {} };
template <class T> constexpr T&& __kairo_now(T&& v) noexcept { return static_cast<T&&>(v); }
template <class F> constexpr auto __kairo_now(__kairo_later<F>&& l) -> decltype(l.f()) { return l.f(); }
template <class Z, class A> inline constexpr bool __kairo_fits = __is_constructible(Z, A);
template <class Z, class F> inline constexpr bool __kairo_fits<Z, __kairo_later<F>> = __is_same(__remove_cv(decltype(static_cast<F*>(nullptr)->operator()())), __remove_cv(Z));
#endif
