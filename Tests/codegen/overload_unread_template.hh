#pragma once

#include <cstdint>
#include <type_traits>
#include <utility>

// Every set has a template (1) with a parameter whose type is a member of a
// type that depends on T, and a plain function (2). `cxx_*` is the same call as
// C++ makes it.

template <class T> struct same { using type = T; };
template <class T> struct to_ptr { using type = T *; };
template <class T> struct only_int { };
template <> struct only_int<int> { using type = int; };

template <class T> inline int pick(T, typename same<T>::type) { return 1; }
inline int pick(std::int64_t, short) { return 2; }
inline int cxx_pick(short h) { return pick(h, h); }
inline int cxx_pick_converted(short h) { return pick((std::int64_t)h, h); }

template <class T> inline int wide(T, typename same<T>::type) { return 1; }
inline int wide(std::int64_t, double) { return 2; }
inline int cxx_wide(short h) { return wide(h, 1); }

// Each takes one argument better: ambiguous to C++.
template <class T> inline int each(T, typename same<T>::type) { return 1; }
inline int each(std::int64_t, int) { return 2; }

template <class T> inline int ref(const T &, const typename same<T>::type &) { return 1; }
inline int ref(std::int64_t, std::int64_t) { return 2; }
inline int cxx_ref(short h) { return ref(h, h); }

struct Obj {
    int by;
    Obj() : by(0) { }
    template <class T> Obj(T, typename same<T>::type) : by(1) { }
    Obj(std::int64_t, short) : by(2) { }
    template <class T> int at(T, typename same<T>::type) const { return 1; }
    int at(std::int64_t, short) const { return 2; }
};
inline int cxx_ctor(short h) { return Obj(h, h).by; }
inline int cxx_at(const Obj &o, short h) { return o.at(h, h); }

// The plain function takes one argument better and none worse.
template <class T> inline int plain(T, typename same<T>::type) { return 1; }
inline int plain(short, std::int64_t) { return 2; }
inline int cxx_plain(short h, std::int64_t q) { return plain(h, q); }

// T = short has no such member, so the template is no candidate.
template <class T> inline int gone(T, typename only_int<T>::type) { return 1; }
inline int gone(std::int64_t, short) { return 2; }
inline int cxx_gone(short h) { return gone(h, h); }

// The second argument does not convert to the template's parameter.
template <class T> inline int noconv(T, typename to_ptr<T>::type) { return 1; }
inline int noconv(std::int64_t, short) { return 2; }
inline int cxx_noconv(short h) { return noconv(h, h); }

// The condition reads a parameter's value, which is no constant here.
template <class T>
inline int value(T a, typename same<T>::type) __attribute__((enable_if(a > 100, "big"))) { return 1; }
inline int value(std::int64_t, short) { return 2; }
inline int cxx_value(short h) { return value(h, h); }

// A variable is an lvalue, which binds no `MoveOnly &&`.
struct MoveOnly {
    MoveOnly() { }
    MoveOnly(MoveOnly &&) { }
    MoveOnly(const MoveOnly &) = delete;
};
template <class T> inline int borrow(MoveOnly &&, T, typename same<T>::type) { return 1; }
inline int borrow(const MoveOnly &, std::int64_t, short) { return 2; }
inline int cxx_borrow(MoveOnly &m, short h) { return borrow(m, h, h); }

// T is int, not a pointer.
template <class T, class U, class = std::enable_if_t<std::is_pointer_v<T>>>
inline int inout(T, U, typename same<U>::type) { return 1; }
inline int inout(int &, std::int64_t, short) { return 2; }
inline int cxx_inout(int &n, short h) { return inout(n, h, h); }

// T is `const char *`.
template <class T, class U, class = std::enable_if_t<!std::is_pointer_v<T>>>
inline int text(T, U, typename same<U>::type) { return 1; }
inline int text(const char *, std::int64_t, short) { return 2; }
inline int cxx_text(short h) { return text("ab", h, h); }

// T has a member `len`.
template <class T, class = void> struct has_len : std::false_type { };
template <class T>
struct has_len<T, std::void_t<decltype(std::declval<const T &>().len())>> : std::true_type { };
struct Base { int x = 0; };
struct Sized : Base { int len() const { return 1; } };
template <class T, class U, class = std::enable_if_t<!has_len<T>::value>>
inline int member(const T &, U, typename same<U>::type) { return 1; }
inline int member(const Base &, std::int64_t, short) { return 2; }
inline int cxx_member(short h) { return member(Sized(), h, h); }
