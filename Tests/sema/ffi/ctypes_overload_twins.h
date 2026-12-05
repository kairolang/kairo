#pragma once
#include <stdio.h>

// Each pair is two C types that import as one Kairo type on some target:
// long / long long (i64 on 64-bit Linux and Darwin), unsigned long /
// unsigned long long (u64 there), double / long double (f64 where long
// double is binary64). The result type names the overload taken.
struct D {};
struct LD {};
struct L {};
struct LL {};
struct UL {};
struct ULL {};

inline D f(double) { puts("double"); return D{}; }
inline LD f(long double) { puts("long double"); return LD{}; }
inline L g(long) { puts("long"); return L{}; }
inline LL g(long long) { puts("long long"); return LL{}; }
inline UL h(unsigned long) { puts("unsigned long"); return UL{}; }
inline ULL h(unsigned long long) { puts("unsigned long long"); return ULL{}; }
