#pragma once

inline int take_cref(const int &x) {
    return x;
}
template <class T>
int take_generic(const T &x) {
    return static_cast<int>(x);
}
template <class T>
int take_forward(T &&x) {
    return static_cast<int>(x);
}
inline int take_value(int x) {
    return x;
}
inline float take_float(const float &x) {
    return x;
}
inline int take_two(const int &a, const int &b) {
    return a * 10 + b;
}
struct Box {
    int v;
    Box(const int &x) : v(x) {}
};
struct Sink {
    Sink() = default;
    int take(const int &x) const {
        return x;
    }
};
