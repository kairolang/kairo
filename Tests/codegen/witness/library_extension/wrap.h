#pragma once

template <class T> struct Wrap {
    T v;
    Wrap() : v() {}
    Wrap(T v) : v(v) {}
    T get() const { return v; }
    const T *at() const { return &v; }
};
