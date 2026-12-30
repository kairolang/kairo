#pragma once
inline int cxx_made = 0;
inline int cxx_hit() { return ++cxx_made; }
[[gnu::pure]] __attribute__((noinline)) inline int dflt(int a, int b = cxx_hit()) { return a + b; }
inline thread_local int cxx_first = cxx_hit();
struct Fd { int v = cxx_hit(); };
