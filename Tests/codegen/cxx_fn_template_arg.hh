#pragma once

template <class T> T twice_t(T x) { return x * 2; }
inline int apply(int (*f)(int), int x) { return f(x); }

inline int ident(int x) { return x + 1; }
inline double ident(double x) { return x; }
inline int apply2(int (*f)(int)) { return f(3); }

struct Stream {
    int n = 0;
    Stream& operator<<(int v) { n += v; return *this; }
    Stream& operator<<(Stream& (*m)(Stream&)) { return m(*this); }
};

template <class S> S& bump(S& s) { s.n += 100; return s; }
