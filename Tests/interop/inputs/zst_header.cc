// Included by zst_header.k: Kairo's layout of each record, asserted in C++.
#include "zst_header.hh"

namespace z = ::zst_header;

static_assert(sizeof(z::Tagged) == 1 && __builtin_offsetof(z::Tagged, x) == 0, "Tagged");
static_assert(sizeof(z::Mixed) == 8 && alignof(z::Mixed) == 8 && __builtin_offsetof(z::Mixed, k) == 0, "Mixed");
static_assert(sizeof(z::Al) == 8 && alignof(z::Al) == 8 && __builtin_offsetof(z::Al, x) == 0, "Al");
static_assert(sizeof(z::Aligned) == 8 && alignof(z::Aligned) == 8 && __builtin_offsetof(z::Aligned, x) == 0, "Aligned");
static_assert(sizeof(z::Holder) == 16 && __builtin_offsetof(z::Holder, n) == 8, "Holder");
static_assert(sizeof(z::Wide) == 24 && __builtin_offsetof(z::Wide, n) == 16, "Wide");

int use() {
    z::Tagged t{};
    t.x = 3;
    z::Holder h{};
    h.n = 4;
    return t.x + static_cast<int>(h.n);
}
