#pragma once
// The macros in sight decide which one a call takes. u64 is `unsigned long` on
// some targets and `unsigned long long` on others
#ifdef SIZE_MAX
inline int width(unsigned long) { return 64; }
inline int width(unsigned long long) { return 64; }
#endif
template <class T> int width(T) { return 8; }
