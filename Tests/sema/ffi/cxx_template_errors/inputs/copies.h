#pragma once

// Takes its argument by reference and copies it in the body.
template <class T> int keep_copy(const T &t) {
    T c = t;
    (void)c;
    return 1;
}
