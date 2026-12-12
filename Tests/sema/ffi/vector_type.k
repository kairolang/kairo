// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
//
// A GNU vector typedef of a lane shape at its natural alignment imports as
// the lane type (`v2di` is `__builtin_i64x2`), so a value round-trips
// between C++ calls. An under-aligned typedef (`v2di_u`, aligned(1)) is its
// own opaque: a `*const v2di` promises 16-byte alignment, so it reaches a
// `const v2di_u *` parameter only through an explicit unsafe cast.

ffi "c++" import "vector_type.h"
ffi "c++" import "emmintrin.h"

fn round_trip(p: unsafe *const v2di) -> i32 {
    var a = mk()
    var b = both(a, a)
    var c = load(unsafe (p as unsafe *const v2di_u))
    return use(both(b, c))
}

fn ext() -> i32 {
    var f = mkf()
    return usef(f)
}

fn sse(p: unsafe *const __m128i) -> i32 {
    var v = _mm_loadu_si128(unsafe (p as unsafe *const __m128i_u))
    var w = _mm_set1_epi8(65)
    return _mm_movemask_epi8(_mm_cmpeq_epi8(v, w))
}

// emmintrin.h is x86's.
// REQUIRES: host-x86_64
