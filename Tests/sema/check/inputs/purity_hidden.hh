#pragma once

inline int events = 0;
inline int event() { return ++events; }

inline int limit = 4;
[[gnu::pure]] inline int called(int a, int b = event()) { return a + b; }
[[gnu::pure]] inline int folded(int a, int b = 2 + 1) { return a + b; }
[[gnu::pure]] inline int reads(int a, int b = limit) { return a + b; }

inline thread_local int counted = event();
inline thread_local int constant = 3;
inline int &alias = limit;

struct Pair {
    int v = 2;
};
