#pragma once
#include <cstdarg>
#include <utility>

// The body reads the `...` argument back with `va_arg` as whatever type it
// names.
template <class T> void steal_va(int n, ...) {
    va_list ap;
    va_start(ap, n);
    T *p = va_arg(ap, T *);
    T s(std::move(*p));
    (void)s;
    va_end(ap);
}

template <class T> void read_va(int n, ...) {
    va_list ap;
    va_start(ap, n);
    (void)va_arg(ap, const T *);
    va_end(ap);
}

// `T` is deduced from the declared parameter; the object is in the `...`.
template <class T> void take_va(int n, T *hint, ...) {
    va_list ap;
    va_start(ap, hint);
    T *p = va_arg(ap, T *);
    T s(std::move(*p));
    (void)s;
    va_end(ap);
}

// A declared parameter followed by `...`: the declared one is read as usual.
template <class T> void look_va(T *p, ...) { (void)p->id; }
