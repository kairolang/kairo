#pragma once

// Takes its argument by reference and copies it in the body, in a branch type
// checking does not judge: the copy is the backend's to refuse.
template <class T> int keep_copy(const T &t) {
    if constexpr (sizeof(T) > 0) {
        T c = t;
        (void)c;
    }
    return 1;
}
