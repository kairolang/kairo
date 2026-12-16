#include "bag.k"

// A range `for` over each record walks its `op in`: the non-const one
// writes through the element, the const one reads it. 60 + 6 + 30 + 7 + 100.
int main() {
    bag::Bag b;
    for (int& x : b) x *= 10;
    const bag::Bag& cb = b;
    int s = 0;
    for (const int& x : cb) s += x;
    const int* p = cb.data();
    for (decltype(sizeof(0)) i = 0; i < cb.size(); ++i) s += p[i] / 10;
    bag::Words w;
    for (int x : w) s += x;
    bag::Pair pr;
    for (int x : pr) s += x;
    return s + pr.first();
}
