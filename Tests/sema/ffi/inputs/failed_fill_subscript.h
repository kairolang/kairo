#pragma once

// a class template whose instantiation always fails for a wide key, so the
// fill of M<string, int> fails
template <class K, class V> struct M {
    static_assert(sizeof(K) == 1, "byte keys only");
    V v;
    V &operator[](const K &) { return v; }
};
