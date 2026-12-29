// Tests/cli/driver/incremental_iface_pch_again.k: both functions are sound,
// but no translation unit may instantiate the two for one T. Each brings a
// friend `which(Key<T>)` with a body
#pragma once

template <class T> struct Key {};

template <class T, int N> struct Once {
    int v = N;
    friend int which(Key<T>) { return N; }
};

template <class T> int first(T) { return Once<T, 1>().v; }
template <class T> int second(T) { return Once<T, 2>().v; }
