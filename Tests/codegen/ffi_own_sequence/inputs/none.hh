#pragma once

// No ',' of a number, a flag or a pointer and a value of a class, a union or an
// enum compiles after this line
template <class L, class R>
    requires(!__is_class(__remove_cvref(L)))
void operator,(L &&, R &&) = delete;

struct Point {
    int x;
    Point(int v) : x(v) {}
    Point(const Point &o) : x(o.x) {}
    ~Point() {}
    int value() const { return x; }
};

inline Point make_point(int x) { return Point(x); }
