// pair_main.cpp: a C++ host calling the methods of `extend <T> Pair<T>`
// through the companion struct, on an instance Kairo made and on one only
// this file makes.
#include "pairext.k"
#include <cstdio>

using E = pairext::__kairo_ext_Pair;

int main() {
    auto p = pairext::make(3, 4);
    std::printf("first %d empty %d sum %d\n", E::first(&p), (int)E::is_empty(&p), pairext::sum(p));
    auto fp = E::first_ptr(&p);
    std::printf("ptr %d\n", fp.__value() ? *fp.__value() : -1);

    pairext::Pair<double> d(1.5, 2.5);
    std::printf("double %g empty %d\n", E::first(&d), (int)E::is_empty(&d));
    return 0;
}
