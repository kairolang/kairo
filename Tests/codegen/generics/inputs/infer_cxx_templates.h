#pragma once
#include <cstddef>
namespace tp {
template <class T> T twice(T x) { return x + x; }
template <class T> std::size_t sz(T) { return sizeof(T); }
template <class T> std::size_t szref(const T&) { return sizeof(T); }
template <class T> std::size_t szmut(T& x) { x = x + 1; return sizeof(T); }
template <class T> std::size_t szptr(T* p) { return sizeof(T) * 100 + (std::size_t)(*p); }
template <class T, class U> std::size_t two(T, U) { return sizeof(T) * 10 + sizeof(U); }
template <class T, std::size_t N> std::size_t arrn(T (&)[N]) { return N * 100 + sizeof(T); }
template <class T> struct Wrap {
    T v;
    Wrap(T x) : v(x) {}
    std::size_t s() const { return sizeof(T); }
};
template <class T> struct Pair2 {
    T a;
    T b;
    Pair2(T x, T y) : a(x), b(y) {}
};
inline int &gref(int &x) { return x; }
inline const int &cref(const int &x) { return x; }
}
