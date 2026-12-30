#pragma once

inline int gauge(int n) { return n + 1; }

#if defined(LOUD)
inline int loose(int n) { int spare; return n; }
#endif
