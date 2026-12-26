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
