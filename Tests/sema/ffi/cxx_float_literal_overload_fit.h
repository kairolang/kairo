#pragma once
inline int g(_Float16) { return 16; }
inline int g(float) { return 32; }
inline int w(float) { return 32; }
inline int w(long double) { return 80; }
