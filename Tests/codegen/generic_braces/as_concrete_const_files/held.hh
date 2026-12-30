// A constant of main.k that a call gives its value.
#ifndef HELD
#define HELD
inline int seen() { return 2147483647; }
static const int held = seen();
#endif
