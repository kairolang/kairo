// The C++ side of enable_if_record_fields.k: an overload pair that
// SFINAE splits on whether `T` has a member `a` the template can name.
#pragma once
#include <type_traits>
#include <utility>

template <class T, class = void> struct has_a : std::false_type {};
template <class T> struct has_a<T, std::void_t<decltype(std::declval<T>().a)>> : std::true_type {};

template <class T, std::enable_if_t<has_a<T>::value, int> = 0>
int field_a(const T& t) { return t.a; }
template <class T, std::enable_if_t<!has_a<T>::value, int> = 0>
int field_a(const T&) { return 100; }
