#pragma once

inline int next_value() {
    static int n = 0;
    return ++n;
}

template <class... Rest>
[[gnu::pure]] inline int first_of(int first = next_value(), Rest... rest) {
    return first;
}
