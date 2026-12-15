#pragma once
// A C++ class whose members a Kairo file defines, beside a class of its own.
namespace lib {
struct Bag {
    struct Key {
        int k;
    };
    int n = 3;
    int get(int x) const;
    int add(int x);
    int operator+(int x) const;
    static int make(const Key &k);
};
} // namespace lib
