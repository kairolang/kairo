#pragma once

inline int thrower(int v) {
    throw v;
}

inline int caught(int (*f)(int), int v) {
    try {
        return f(v);
    } catch (int e) {
        return e + 1;
    }
}
