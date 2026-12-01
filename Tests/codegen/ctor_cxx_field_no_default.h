#pragma once
struct NoDef {
    int n;
    explicit NoDef(int v) : n(v) {}
};
struct DelDef {
    int n;
    DelDef() = delete;
    DelDef(int v) : n(v) {}
};
struct AnyCtor {
    int n = 5;
    template <class... A> AnyCtor(A&&...) {}
};
template <class T> struct Agg {
    T v;
    int tag() { return 7; }
};
