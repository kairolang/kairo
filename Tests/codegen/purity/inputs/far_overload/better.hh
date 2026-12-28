#pragma once
#include "seen.hh"

inline int runs = 0;
inline int take_runs() {
    int n = runs;
    runs = 0;
    return n;
}

inline int named(Z &a) { ++runs; return a.v; }
template <class T> inline int plain(T &a) { ++runs; return a.v; }
inline int operator-(Z &a) { ++runs; return a.v; }
inline int operator*(Z &a, Z &b) { ++runs; return a.v; }
inline int c_named(int x, int y) { ++runs; return x; }
