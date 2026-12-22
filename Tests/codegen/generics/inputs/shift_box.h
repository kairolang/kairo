#pragma once

template <class T> struct ShiftBox {
    T v;
    ShiftBox(T v) : v(v) {}
    T get() const { return v; }
};
