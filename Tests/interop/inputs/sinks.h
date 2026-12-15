#pragma once

// C++ `T&&` parameters: one that takes its argument, one that never does,
// one that takes it only when told to, and one that hands it back
template <class T> struct Sink {
    T held;
    explicit Sink(T &&t) : held(static_cast<T &&>(t)) {}
};

template <class T> int look(T &&) { return 1; }

template <class T> bool take_if(bool yes, T &&t) {
    if (yes) {
        T taken(static_cast<T &&>(t));
        (void)taken;
    }

    return yes;
}

template <class T> struct Pass {
    static T &&through(T &&t) { return static_cast<T &&>(t); }
};
