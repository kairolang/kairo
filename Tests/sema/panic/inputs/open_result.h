#pragma once

template <class T> struct Fwd {
    T v;
    Fwd(T v) : v(v) {}
    T get() const { return v; }
    const T *at() const { return &v; }
    const Fwd &me() const { return *this; }
    auto call_m() const { return v.m(); }
    decltype(auto) exact_m() const { return v.m(); }
    static auto static_m(const T &t) { return t.m(); }
    auto operator+(int) const { return v.m(); }
    auto operator-() const { return v.m(); }
    auto operator+=(int) { return v.m(); }
    auto operator()(int) const { return v.m(); }
};

template <class T> auto free_m(const Fwd<T> &w) { return w.v.m(); }
