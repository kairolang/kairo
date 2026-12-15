#include "ffi_header_noexcept.h"

int boom(int x) {
    if (x < 0) {
        throw x;
    }
    return x;
}

extern "C" int c_given(int x) noexcept { return x; }

template <class F> static bool caught(F f) {
    try {
        (void)f();
    } catch (int) {
        return true;
    }
    return false;
}

int check() {
    if (c_sure(1) + c_old(2) + c_maybe(3) + ffi_header_noexcept::cxx_sure(4) + ffi_header_noexcept::cxx_plain(5) != 15) return 1;
    if (!caught([] { return c_maybe(-1); })) return 2;
    if (!caught([] { return ffi_header_noexcept::cxx_plain(-1); })) return 3;
    return 0;
}

int abort_c() { return caught([] { return c_sure(-1); }); }
int abort_cxx() { return caught([] { return ffi_header_noexcept::cxx_sure(-1); }); }
