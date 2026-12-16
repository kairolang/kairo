#pragma once
namespace cm {
template <class T> struct Wrap {
  T v;
  Wrap(T x) : v(x) {}
  T twice() const { return v + v; }
};
template <class T, class U> struct Two {
  T a;
  U b;
  Two(const T &x, const U &y) : a(x), b(y) {}
};
template <class T, class D = long long> struct Def {
  T a;
  D d;
  Def(T x) : a(x), d(4) {}
};
template <class T> struct Ref {
  T *p;
  Ref(T &x) : p(&x) {}
  T get() const { return *p; }
};
template <class T> using Alias = Wrap<T>;

// deduced as C++ deduces it: by a guide, and through a constructor template
template <class T> struct Guided {
  T v;
  Guided(T x) : v(x) {}
  int n() const { return (int)sizeof(T); }
};
Guided(short) -> Guided<long long>;
template <class T> struct Conv {
  T v;
  Conv(T x) : v(x) {}
  template <class U> Conv(U x, T y) : v(y) {}
  int n() const { return (int)sizeof(T); }
};
} // namespace cm
