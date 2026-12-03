#pragma once
struct NoDefault {
    int n;
    explicit NoDefault(int v) : n(v) {}
};
// clang deletes the implicit default constructor of each of these three
struct ConstAgg {
    const int c;
};
struct RefAgg {
    int& r;
};
struct NoDefAgg {
    NoDefault d;
};
template <class T> struct Agg {
    T v;
};
// these three keep one
struct OkAgg {
    int a;
    int b = 2;
};
struct ConstInitAgg {
    const int c = 3;
};
struct NestedOkAgg {
    OkAgg inner;
    int k;
};
inline ConstAgg make_const(int v) { return ConstAgg{v}; }
