// The host reads the C library's own macros, which <math.h> brings in only when
// the C++ library's wrapper of that name reaches the C header behind it.
#include <iostream>
#include "use_math.k"

int main() {
    std::cout << (use_math::one() == 1 && FP_NAN != FP_ZERO) << "\n";
}
