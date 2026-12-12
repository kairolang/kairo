// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// REQUIRES: host-x86_64
//
// The SSE vector typedefs are the lane types: a lane vector is passed to an
// intrinsic by value and by pointer, and an intrinsic's result has the lane
// operators. `__m128i_u` and `__m128_u` (alignment 1) are their own types: a
// value written through a `*__m128i_u` to an odd address and read back
// through `__builtin_bitcast` keeps its lanes, and a generic instantiated with
// `__m128_u` and with `__builtin_f32x4` is two instances. A bit cast between
// `__m128` and `__builtin_f32x4` is the one instance of one type.

ffi "c++" import "emmintrin.h"

import std::io

fn <T> isv() -> bool {
    return __builtin_simd_is_vector<T>()
}

fn main() -> i32 {
    var a: __builtin_i64x2 = [1, 2]
    var s                  = _mm_add_epi64(a, a) + a
    // CHECK: add 3 6
    io::println(f"add {s[0]} {s[1]}")
    var al: __builtin_i64x2 = [5, 6]
    var l                   = _mm_load_si128(unsafe &al)
    // CHECK: load 5 6
    io::println(f"load {l[0]} {l[1]}")
    var        buf: [u8; 40]
    var unsafe *q            = unsafe ((&buf[1]) as unsafe *__m128i_u)
    unsafe {
        _mm_storeu_si128(q, s)
    }

    var back = __builtin_bitcast<__builtin_i64x2, __m128i_u>(unsafe *q)
    var r    = _mm_loadu_si128(q)
    // CHECK: odd 3 6 3 6
    io::println(f"odd {back[0]} {back[1]} {r[0]} {r[1]}")
    var f: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var m                  = __builtin_bitcast<__m128, __builtin_f32x4>(f)
    var z                  = _mm_add_ps(m, f)
    // CHECK: ps 2 8
    io::println(f"ps {z[0] as i32} {z[3] as i32}")
    // CHECK: isv false true true
    io::println(
        f"isv {isv<__m128_u>()} {isv<__builtin_f32x4>()} {isv<__m128>()}",
    )

    return 0
}
