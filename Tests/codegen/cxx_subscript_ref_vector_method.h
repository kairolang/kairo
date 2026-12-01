#pragma once
// One slot per key 0..3; `operator[]` returns the slot by reference, as a
// C++ map does.
template <class K, class V> struct Slots {
    V slot[4];
    V &operator[](const K &k) { return slot[k]; }
};
