#pragma once
inline int guard(int (*f)(int), int x) { return f(x); }
inline void visit(void (*f)(const int &), int x) { f(x); }
template <class T> T twice(T (*f)(T), T x) { return f(f(x)); }
