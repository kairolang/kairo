// The imported sets of by_argument_ambiguous.k. C++ calls `each` and `conv`
// ambiguous as well.
#pragma once
inline int each(int, double) { return 1; }
inline int each(double, int) { return 2; }
inline int conv(long, double) { return 1; }
inline int conv(double, double) { return 2; }
