// Included by zst_nullable_header.k: a nullable of a zero-sized type seen
// from C++.
#include "zst_nullable_header.hh"

namespace z = ::zst_nullable_header;
using MN = ::builtin::Null<z::Marker>;

static_assert(sizeof(MN) == 1 && alignof(MN) == 1, "Marker?");
static_assert(sizeof(z::Rec) == 2 && __builtin_offsetof(z::Rec, x) == 1, "Rec");
static_assert(sizeof(z::Wide) == 12, "Wide");

bool present() {
    MN a = z::Marker{};
    MN b = ::builtin::null;
    MN c = a;
    z::Marker& m = c.__value();
    (void)m;
    return !a.is_null() && b.is_null() && !c.is_null();
}
