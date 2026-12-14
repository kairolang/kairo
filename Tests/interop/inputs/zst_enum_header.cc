// Included by zst_enum_header.k: a zero-sized enum seen from C++.
#include "zst_enum_header.hh"

namespace z = ::zst_enum_header;

static_assert(sizeof(z::Plain) == 1 && __kairo_sizeof<z::Plain> == 0, "Plain");
static_assert(sizeof(z::Rec) == 4 && __builtin_offsetof(z::Rec, x) == 0, "Rec");
static_assert(static_cast<unsigned char>(z::Plain::A) == 0, "Plain::A");
static_assert(static_cast<unsigned>(z::Far::A) == 300, "Far::A");

constexpr z::Plain p = z::Plain::A;
static_assert(p == z::Plain::A, "==");

int which(z::Plain v) {
    switch (v) {
    case z::Plain::A:
        return 1;
    }
    return 0;
}
