#include "kit.hh"
#include "other.hh"

#include <cstdio>
#include <utility>

int main() {
    auto a = kit::long_word();
    auto b = other::other_word();
    std::swap(a, b);
    std::printf("%s\n%s\n", a.c_str().c_ptr(), b.c_str().c_ptr());
    std::printf("%s\n", other::twice(kit::word()).c_str().c_ptr());
    std::printf("%zu %zu\n", size_t(kit::length(a)), size_t(kit::length(other::twice(b))));
}
