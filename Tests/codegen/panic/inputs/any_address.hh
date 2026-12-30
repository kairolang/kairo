#pragma once

namespace any_address {
inline int runs = 0;
} // namespace any_address

template <class T>
    requires(__is_class(T))
T *operator&(T &x) {
    ++any_address::runs;
    return __builtin_addressof(x);
}
