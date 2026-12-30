#pragma once

template <class T> int reset(T &&x) { x = {}; return 0; }
template <class T> int reset_n(T &&x) { x.n = {}; return 0; }
template <class T> int read(const T &x) { return 0; }
template <class T> int read_value(T x) { return 0; }
