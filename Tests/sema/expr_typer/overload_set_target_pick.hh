#pragma once

inline int cpick(int x) { return x + 1; }
inline double cpick(double x) { return x; }
inline int capply(int (*f)(int)) { return f(3); }
