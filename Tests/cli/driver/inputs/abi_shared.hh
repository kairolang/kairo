// What the shared library of abi_shared.cpp offers: a C function, and a function
// and a variable with mangled names, as a Kairo library's have. `both` is one
// that the library and a program that calls it each have a copy of.
#pragma once
extern "C" int c_total(int n);

namespace klib {
int        number();
extern int count;

inline int both() {
    return 1;
}
}  // namespace klib
