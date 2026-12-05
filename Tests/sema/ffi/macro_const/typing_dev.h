#pragma once
#define DEV_BASE 4000
#define DEV_PORT (DEV_BASE + 5)
#define DEV_MASK 0xFFFFFFFF
#define L1 1L
#define LL1 1LL
inline int f(long) { return 1; }
inline int f(long long) { return 2; }
