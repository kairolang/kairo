#pragma once

inline void bump_ref(int &x) { x += 1; }
inline void bump_ptr(int *x) { *x += 1; }
inline int read_ref(const int &x) { return x; }
