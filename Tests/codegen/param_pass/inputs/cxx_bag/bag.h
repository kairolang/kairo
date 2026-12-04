#pragma once
// Bag has a user copy constructor, so it is not trivially copyable.
struct Bag {
    int n = 0;
    Bag() = default;
    Bag(const Bag& o) : n(o.n) {}
    int size() const { return n; }
};
// Defined by the Kairo file.
namespace lib {
int count(const Bag& b);
int count_plain(const Bag& b);
int by_value(Bag b);
}
