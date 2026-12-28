#pragma once
// The macros in sight decide which one a call takes
#ifdef SIZE_MAX
inline int width(unsigned long) { return 64; }
#endif
template <class T> int width(T) { return 8; }
