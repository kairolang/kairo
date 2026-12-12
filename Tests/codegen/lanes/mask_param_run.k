// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A generic select wrapper over `__builtin_simd_mask<V>` is called with V
// deduced from the vector arguments, and selects lane by lane.

import std::io

fn <V> sel(m: __builtin_simd_mask<V>, a: V, b: V) -> V {
    return __builtin_simd_select<V>(m, a, b)
}

fn main() -> i32 {
    var a: __builtin_i32x4 = [1, 20, 3, 40]
    var b: __builtin_i32x4 = [10, 2, 30, 4]
    var r                  = sel(a > b, a, b)
    // CHECK: 10 20 30 40
    std::io::println(f"{r[0]} {r[1]} {r[2]} {r[3]}")
    return 0
}
