#pragma once
#include <memory>
#include <vector>

template <class T> struct Hold {
    T v;
    Hold() : v() {}
    T *at() { return &v; }
    const T *at() const { return &v; }
    T get() const { return v; }
    auto call_m() const { return v.m(); }
};

struct Num {
    int n = 7;
    Num() {}
    Num(const Num &o) : n(o.n) {}
    Num(Num &&o) : n(o.n) { o.n = -1; }
};

// Its copy is declared and does not compile: only an elided one is valid.
struct NoBody {
    std::vector<std::unique_ptr<int>> v;
    int n = 4;
    ~NoBody() {}
};

struct Cxx {
    Num l;
    Num &&rv() { return static_cast<Num &&>(l); }
    NoBody nb() const { return NoBody(); }
    int n() const { return l.n; }
};
