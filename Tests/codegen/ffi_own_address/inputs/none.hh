#pragma once

// No '&' of a class, a union or an enum compiles after this line
template <class T>
    requires(__is_class(__remove_cvref(T)) || __is_union(__remove_cvref(T)) || __is_enum(__remove_cvref(T)))
void operator&(T &&) = delete;

struct Point {
    int x = 0;
    int y = 0;

    bool operator==(const Point &) const = default;
};

inline Point make_point(int x, int y) { return Point{x, y}; }
