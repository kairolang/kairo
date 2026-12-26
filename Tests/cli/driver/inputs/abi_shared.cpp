// The library of abi_shared.hh, with the records that abi_number.c is asked for.
// MANGLED gives it the function and the variable, BOTH its copy of `both`, and
// NOTICES the section that the Kairo runtime puts in every library. LIBRARY
// gives it a function of namespace kairo, as a Kairo library has. PROGRAM is a
// program instead, which uses the ones that its number says: 1 the C
// function, 2 the function, 4 `both`, 8 the variable, 16 whether the function is
// there; its exit code is 0 when it is not.
#include "abi_shared.hh"

#define FN own_fn
extern "C" {
#include "abi_number.c"
}

#if defined(PROGRAM)
#if PROGRAM & 16
namespace klib {
__attribute__((weak)) int number();
}
#endif

int main() {
    int sum = 0;
#if PROGRAM & 1
    sum += c_total(0);
#endif
#if PROGRAM & 2
    sum += klib::number();
#endif
#if PROGRAM & 4
    sum += klib::both();
#endif
#if PROGRAM & 8
    sum += klib::count;
#endif
#if PROGRAM & 16
    sum += klib::number == nullptr;
#endif
    return sum == 0;
}
#else
extern "C" int c_total(int n) {
    return n + 1;
}

#if defined(MANGLED)
int klib::number() {
    return 7;
}

int klib::count = 7;
#endif

#if defined(NOTICES)
__attribute__((used, section(".kairo.notices"))) static const char notices[] = "text";
#endif

#if defined(LIBRARY)
namespace kairo {
int library_code() {
    return 1;
}
}  // namespace kairo
#else
// a C++ library's own names: one that only starts with kairo, and one too short
// to be of anything
void kairo_init_heap() {}
extern "C" void _ZT() {}
#endif

#if defined(BOTH)
extern "C" __attribute__((visibility("hidden"))) int uses_both() {
    return klib::both();
}
#endif
#endif
