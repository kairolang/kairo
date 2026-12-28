#pragma once

inline int hidden_runs = 0;

inline int take_hidden_runs() {
    int n = hidden_runs;
    hidden_runs = 0;
    return n;
}

struct Hidden {
    int v = 0;

    template <class T> friend T *operator&(T &x) {
        ++hidden_runs;
        return __builtin_addressof(x);
    }
};
