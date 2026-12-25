#pragma once

inline int events = 0;
inline int event() { return ++events; }
inline int taken() {
    int n = events;
    events = 0;
    return n;
}

__attribute__((const)) inline int with_default(int a = event()) { return a; }

struct FromInt {
    int v;
    FromInt(int x) : v(x + event()) {}
};
__attribute__((const)) inline int with_object(FromInt m = 3) { return m.v; }

template <class T> __attribute__((const)) inline int same(int x) { return x; }
template <> inline int same<long>(int x) { return x + event(); }
template <> inline int same<long long>(int x) { return x + event(); }

struct Watched {
    int      v;
    Watched *operator&() {
        event();
        return this;
    }
};
