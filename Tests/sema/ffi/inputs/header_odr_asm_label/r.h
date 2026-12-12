#pragma once
#ifdef BIG
extern int rfun(int) __asm__("rfun64");
#else
extern int rfun(int);
#endif
