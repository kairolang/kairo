#pragma once
#ifdef WIDE
struct pt { long x; };
long scale(int v);
enum mode { M_A, M_B, M_C };
typedef long count_t;
#else
struct pt { int x; };
int scale(int v);
enum mode { M_A, M_B };
typedef int count_t;
#endif
