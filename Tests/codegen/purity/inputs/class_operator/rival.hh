#pragma once

namespace rival {
inline int runs = 0;

inline int take_runs() {
    int n = runs;
    runs = 0;
    return n;
}
} // namespace rival

template <class T>
    requires(__is_class(T) && sizeof(T) == 24)
T *operator&(T &x) {
    ++rival::runs;
    return __builtin_addressof(x);
}
