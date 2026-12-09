// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty --implicit-check-not=C851W --implicit-check-not=warning
// RUN: %t.exe | %FileCheck %s
//
// A 256- or 512-bit lane vector passed by value inside a file (a `priv`
// function, a generic instance, the splat helper) at a level without
// `avx` is a call the lane rules allow, so the backend's psabi warning is
// not shown for Kairo code.

// BUILD-NOT: psabi

import std::io

priv fn twice(v: __builtin_f32x8) -> __builtin_f32x8 {
    return v + v
}

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var a = __builtin_simd_splat<__builtin_f32x8>(1.5)
    var b = twice(a)
    var c = id(b)
    var w = __builtin_simd_splat<__builtin_f64x8>(2.0)
    var r = id(w)
    var bits = __builtin_bitcast<__builtin_u64x8, __builtin_f64x8>(r)
    // CHECK: 3 2 4611686018427387904
    io::println(f"{c[7]} {r[7]} {bits[0]}")
    return 0
}

// REQUIRES: host-x86_64
