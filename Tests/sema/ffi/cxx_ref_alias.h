#pragma once
// C++ aliases of references, for the cxx_ref_alias_*.k tests
using IntRef = int &;
using CIntRef = const int &;
using IntRRef = int &&;
struct Gadget {
    int v = 1;
    IntRef get();
};
inline void bump(IntRef r) { r += 1; }
template <class T> using Ref = T &;
