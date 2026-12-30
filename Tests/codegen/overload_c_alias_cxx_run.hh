// The overload sets of overload_c_alias_cxx_run.k, and the call a C++ caller
// makes of each. One of `long` and `long long` shares its Kairo type with
// another C type on every target: `long` is i32 on Windows, `long long` is i64
// on 64-bit Linux, and on Darwin it is `long` that is the second one
#pragma once

template <class T> inline int value(T, T, T) { return 1; }
inline int value(long, long, long) { return 2; }
inline int cxx_value(short h, int n) { return value(h, n, n); }

template <class T> inline int wide(T, T, T) { return 1; }
inline int wide(long long, long long, long long) { return 2; }
inline int cxx_wide(short h, int n) { return wide(h, n, n); }

template <class T> inline int uwide(T, T) { return 1; }
inline int uwide(unsigned long long, unsigned long long) { return 2; }
inline int cxx_uwide(unsigned short h, unsigned n) { return uwide(h, n); }

template <class T> inline int cref(const T &, const T &) { return 1; }
inline int cref(const long &, const long &) { return 2; }
inline int cxx_cref(short h, int n) { return cref(h, n); }

template <class T> inline int wcref(const T &, const T &) { return 1; }
inline int wcref(const long long &, const long long &) { return 2; }
inline int cxx_wcref(short h, int n) { return wcref(h, n); }

// `long double` is f64 where it has the format of `double`
#if __LDBL_MANT_DIG__ == 53
using Real = long double;
#else
using Real = double;
#endif
template <class T> inline int real(T, T) { return 1; }
inline int real(Real, Real) { return 2; }
inline int cxx_real(float f, double r) { return real(f, r); }

struct Set {
  int tag = 0;
  Set() {}
  template <class T> Set(T, T) : tag(1) {}
  Set(long, long) : tag(2) {}
  template <class T> int wide(T, T) { return 1; }
  int wide(long long, long long) { return 2; }
};
inline int cxx_made(short h, int n) { return Set(h, n).tag; }
inline int cxx_member(short h, int n) { return Set().wide(h, n); }

template <class T> inline int rref(T &&, T &&) { return 1; }
inline int rref(long long &&, long long &&) { return 2; }
template <class T> inline int lrref(T &&, T &&) { return 1; }
inline int lrref(long &&, long &&) { return 2; }
inline int cxx_rref(short h, int n) {
  return rref(short(h), int(n)) * 10 + lrref(short(h), int(n));
}

// an argument that is a C++ reference to a number
struct Cells {
  int i = 1;
  short h = 1;
  int &whole() { return i; }
  const short &half() const { return h; }
};
inline int cxx_refs(Cells &c) {
  return wide(c.whole(), c.half(), c.whole()) * 10 + value(c.whole(), c.half(), c.whole());
}

// what the parameter receives is the value
inline long long sum(long a, long long b, const long &c, const long long &d) {
  return a + b * 10 + c * 100 + d * 1000;
}

// a parameter's type may be written with names only the declaration has
inline long long after(long long a, decltype(a) b) { return a * 10 + b; }
inline long lafter(long a, decltype(a) b) { return a * 10 + b; }
template <class Elem> struct Box {
  typedef long long Word;
  typedef long Half;
  Word w = 0;
  void put(Word a) { w += a; }
  void put_ref(const Word &a) { w += a; }
  void half(Half a) { w += a; }
  long long get() const { return w; }
};
