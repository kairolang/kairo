#pragma once
inline int f1(int) { return 1; }
inline int f1(long) { return 2; }
inline int f2(unsigned) { return 1; }
inline int f2(unsigned long) { return 2; }
inline int f3(long) { return 1; }
inline int f3(long long) { return 2; }
inline int f4(unsigned long) { return 1; }
inline int f4(unsigned long long) { return 2; }
