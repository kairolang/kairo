#pragma once
#include <utility>

// A pointer a call returns, which points into the object the call was given.
template <class T> struct Holder {
    T t;
    T *get() { return &t; }
    T *other(T &o) { return &o; }
};
template <class T> T *same(T *p) { return p; }

template <class T> void steal_via_getter(Holder<T> &h) {
    T *q = h.get();
    T s(std::move(*q));
    (void)s;
}
template <class T> void steal_via_free_call(T &x) {
    T *q = same(&x);
    T s(std::move(*q));
    (void)s;
}
template <class T> void steal_via_getter_inline(Holder<T> &h) {
    T s(std::move(*h.get()));
    (void)s;
}

// The pointer comes from another object: `h` keeps its value.
template <class T> void steal_from_other(Holder<T> &h, Holder<T> &o) {
    T *q = o.get();
    T s(std::move(*q));
    (void)s;
    (void)h;
}

// A method that returns its argument's address, not the receiver's: the
// argument is moved, the receiver is not.
template <class T> void steal_via_other(Holder<T> &h, T &x) {
    T *q = h.other(x);
    T s(std::move(*q));
    (void)s;
}
