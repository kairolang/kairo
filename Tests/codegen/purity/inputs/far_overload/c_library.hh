#pragma once
#include <stdlib.h>

inline int others = 0;
inline int take_others() {
    int n = others;
    others = 0;
    return n;
}

inline int abs(unsigned long x) { ++others; return 100; }
template <class T> inline int abs(T &x) { ++others; return 100; }
inline long labs(int x) { ++others; return x; }
inline long long llabs(long x) { ++others; return x; }
