// Corpus for cxx_const_element_range_run.k and cxx_const_element_range_err.k.
#pragma once

namespace ce {
// A range of const elements reached through a mutable object: its
// non-const begin() returns a raw `const int*`.
struct ConstInts {
    int d[3] = {1, 2, 3};
    const int *begin() { return d; }
    const int *end() { return d + 3; }
};

// The same through an iterator class whose `*it` is `const int&`.
struct It {
    const int *p;
    const int &operator*() const { return *p; }
    It &operator++() { ++p; return *this; }
    bool operator!=(const It &o) const { return p != o.p; }
};

struct ConstIntsIt {
    int d[2] = {10, 20};
    It begin() { return It{d}; }
    It end() { return It{d + 2}; }
};
} // namespace ce
