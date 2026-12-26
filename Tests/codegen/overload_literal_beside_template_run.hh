// The imported sets of overload_literal_beside_template_run.k. A `cxx_` macro
// is the same call as a C++ caller writes it.
#pragma once

// 1: the function, 2: the template
inline int wide(long) { return 1; }
template <class T> inline int wide(T) { return 2; }
inline int real(double) { return 1; }
template <class T> inline int real(T) { return 2; }
inline int single(float) { return 1; }
template <class T> inline int single(T) { return 2; }
inline int same(int) { return 1; }
template <class T> inline int same(T) { return 2; }
inline int narrow(unsigned char) { return 1; }
template <class T> inline int narrow(T) { return 2; }
inline int cref(long) { return 1; }
template <class T> inline int cref(const T &) { return 2; }
inline int pack(long) { return 1; }
template <class... T> inline int pack(T...) { return 2; }
inline int second(long, int) { return 1; }
template <class T> inline int second(T, int) { return 2; }
inline int both(float, float) { return 1; }
template <class T> inline int both(T, T) { return 2; }
inline int flag(bool) { return 1; }
template <class T> inline int flag(T) { return 2; }
inline int letter(char32_t) { return 1; }
template <class T> inline int letter(T) { return 2; }
inline int pointer(const int *) { return 1; }
template <class T> inline int pointer(T *) { return 2; }

// 1: long, 2: unsigned long
inline int large(long) { return 1; }
inline int large(unsigned long) { return 2; }
// 1: unsigned, 2: long
inline int hex(unsigned) { return 1; }
inline int hex(long) { return 2; }
// 1: long, 2: the template
inline int deduced(long) { return 1; }
template <class T> inline int deduced(T) { return 2; }
template <class T> inline int worst(T, double) { return 1; }
inline int worst(decltype(sizeof(0)), int) { return 2; }
// 1: int, 2: long
inline int low(int) { return 1; }
inline int low(long) { return 2; }

struct Obj {
  int tag = 0;
  Obj() {}
  Obj(long) : tag(1) {}
  template <class T> Obj(T) : tag(2) {}
  int m(long) { return 1; }
  template <class T> int m(T) { return 2; }
};

inline int cxx_literals() {
  Obj o;
  bool ok = wide(1) == 2 && wide(-1) == 2 && wide(1L) == 1 &&
            wide(3000000000) == 1 && real(1) == 2 && real(1.5) == 1 &&
            single(1.5) == 2 && single(1.5f) == 1 && same(1) == 1 &&
            narrow(7) == 2 && cref(1) == 2 && pack(1) == 2 &&
            second(1, 1) == 2 && both(1.5, 1.5) == 2 && flag(true) == 1 &&
            letter(U'a') == 1 && pointer(nullptr) == 1 &&
            large(3000000000) == 1 && low(-2147483648) == 2 &&
            hex(0xFFFFFFFF) == 1 && hex(4294967295) == 2 &&
            deduced(0xFFFFFFFF) == 2 && Obj(1).tag == 2 && o.m(1) == 2;
  return ok ? 1 : 0;
}
inline int cxx_values(int n, long l, float f) {
  bool ok = wide(n) == 2 && wide(l) == 1 && real(n) == 2 && single(f) == 1 &&
            same(n) == 1 && Obj(n).tag == 2 && worst(sizeof(n), 1) == 2;
  return ok ? 1 : 0;
}
