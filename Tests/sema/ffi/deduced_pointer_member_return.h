#pragma once
struct Arr {
    int d[3] = {1, 2, 3};
    const int* begin() const { return d; }
    const int* end() const { return d + 3; }
};
template <class T> struct View {
    T* t;
    auto* as_arr() const { return t; }
};
inline View<Arr> make_view() { static Arr a; return View<Arr>{&a}; }
