#pragma once

inline int ident(int x) { return x; }
inline double ident(double x) { return x; }

struct Stream {
    Stream& operator<<(int v) { return *this; }
    Stream& operator<<(Stream& (*m)(Stream&)) { return m(*this); }
};
