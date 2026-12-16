#pragma once
// Containers whose operator[] hands back a reference to a callable element.
#include <vector>

typedef int (*IntFn)(int);
inline int add_one(int x) { return x + 1; }
inline int times_two(int x) { return x * 2; }
inline std::vector<IntFn> fn_table() { return {add_one, times_two}; }

struct Adder {
    int base;
    int operator()(int x) const { return base + x; }
};
inline std::vector<Adder> adder_table() { return {Adder{10}, Adder{100}}; }
