// The overload sets of overload_by_argument_cxx_run.k, and the call a C++
// caller makes of each, so Kairo's choice is compared with C++'s own.
#pragma once

struct Base { int b = 0; };
struct Derived : Base { int d = 0; };

// an exact argument beside a converted one
template <class T> inline int gen(T, double) { return 1; }
inline int gen(long, double) { return 2; }
inline int cxx_gen(int n) { return gen(n, n); }

inline int two(int, double) { return 1; }
inline int two(long, double) { return 2; }
inline int cxx_two(int n) { return two(n, n); }

// a promotion beside a conversion
inline int prom(long) { return 2; }
inline int prom(int) { return 1; }
inline int cxx_prom(short h) { return prom(h); }

inline int uprom(unsigned long) { return 2; }
inline int uprom(unsigned) { return 1; }
inline int cxx_uprom(char32_t c) { return uprom(c); }

inline int fprom(long double) { return 2; }
inline int fprom(double) { return 1; }
inline int cxx_fprom(float f) { return fprom(f); }

inline int rprom(const long &, double) { return 2; }
inline int rprom(const int &, double) { return 1; }
inline int cxx_rprom(short h) { return rprom(h, h); }

// a qualification conversion beside a derived-to-base one
inline int qual(const Base *, double) { return 2; }
inline int qual(const Derived *, double) { return 1; }
inline int cxx_qual(Derived *p, int n) { return qual(p, n); }

// a C variadic tail is the worst an argument can be taken
inline int tail(int, ...) { return 2; }
inline int tail(int, double) { return 1; }
inline int cxx_tail(int n) { return tail(n, n); }

// a default the call leaves out is no argument
inline int dflt(long, double, int = 0) { return 2; }
inline int dflt(int, double) { return 1; }
inline int cxx_dflt(int n) { return dflt(n, n); }

struct Obj {
  int tag = 0;
  Obj() {}
  template <class T> Obj(T, double) : tag(1) {}
  Obj(long, double) : tag(2) {}

  template <class T> int gen(T, double) { return 1; }
  int gen(long, double) { return 2; }
  int two(int, double) { return 1; }
  int two(long, double) { return 2; }
  int prom(long) { return 2; }
  int prom(int) { return 1; }
  int operator()(int, double) { return 1; }
  int operator()(long, double) { return 2; }
  int operator+(long) const { return 2; }
  int operator+(int) const { return 1; }
};

inline int cxx_ctor(int n) { return Obj(n, n).tag; }

// a member operator beside a free one: the object is an argument of both
struct Lhs { int operator-(double) const { return 1; } };
inline int operator-(const Lhs &, long) { return 2; }
struct Rhs { int operator-(long) const { return 1; } };
inline int operator-(const Rhs &, int) { return 2; }
inline int cxx_minus(short h) { return Rhs() - h; }

// size_t is the identity for a usize
template <class T> inline int size(T) { return 1; }
inline int size(decltype(sizeof(0))) { return 2; }
inline int cxx_size(decltype(sizeof(0)) z) { return size(z); }

// T is two types
template <class T> inline int same(T, T) { return 1; }
inline int same(long long, double) { return 2; }
inline int cxx_same(long long w) { return same(w, 1); }
template <class T> inline int alone(T, T) { return 1; }
template <class T> inline int ptrs(T *, T *) { return 1; }
inline int ptrs(const int *, const int *) { return 2; }
inline int cxx_ptrs(int *p) { return ptrs(p, nullptr); }
template <class T> inline int three(T, T, T) { return 1; }
inline int three(long, long, long) { return 2; }
inline int cxx_three(short h) { return three(h, h, 1); }
template <class T> inline int byref(const T &, const T &) { return 1; }
inline int byref(long, long) { return 2; }
inline int cxx_byref(short h) { return byref(h, 1); }
template <class T> inline int flt(T, T) { return 1; }
inline int flt(double, double) { return 2; }
inline int cxx_flt(float f) { return flt(f, 1.5); }

// ... beside a template that takes the literal by `...`
template <class T> inline int dots(T, T) { return 1; }
template <class T> inline int dots(T, ...) { return 2; }
inline int cxx_dots(short h) { return dots(h, 1); }

// ... with another parameter written in the call, or given by the object
template <class R, class T> inline int part(T, T) { return 1; }
template <class R> inline int part(double, double) { return 2; }
inline int cxx_part(float f) { return part<int>(f, 1.5); }
template <class C> struct Holder {
  C held = 0;
  template <class T> int two(T, T) { return 1; }
  int two(double, double) { return 2; }
  template <class T> int ptr(T *, T *) { return 1; }
  int ptr(const void *, const void *) { return 2; }
  template <class T> int own(C, T) { return 1; }
  int own(double, double) { return 2; }
};
inline int cxx_two(float f) { return Holder<short>().two(f, 1.5); }
inline int cxx_two_int(int n) { return Holder<short>().two(n, 1); }
inline int cxx_ptr(int *p) { return Holder<short>().ptr(p, nullptr); }
inline int cxx_own(int n) { return Holder<short>().own(1, n); }

// T inside the parameter's type, and a `T &`, which no literal binds
template <class T> struct Node { T val; };
inline Node<int> *node() { static Node<int> one; return &one; }
template <class T> inline int link(Node<T> *, Node<T> *) { return 1; }
inline int link(const void *, const void *) { return 2; }
inline int cxx_link() { return link(node(), nullptr); }
template <class T> inline int call(T, void (*)(T)) { return 1; }
inline int call(long long, void *) { return 2; }
inline int cxx_call(int n) { return call(n, nullptr); }
template <class T> inline int lref(T, T &) { return 1; }
inline int lref(double, double) { return 2; }
inline int cxx_lref(int n) { return lref(n, 1); }
template <class R, class T> inline int part_lref(T, T &) { return 1; }
template <class R> inline int part_lref(double, double) { return 2; }
inline int cxx_part_lref(int n) { return part_lref<int>(n, 1); }
