// RUN: rm -f %t.exe
// RUN: %kairo %s -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: if grep -qw avx2 /proc/cpuinfo && grep -qw fma /proc/cpuinfo; then %t.exe | %FileCheck %s; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// Run-time proof on a CPU with AVX2 and FMA (the RUN line checks the CPU,
// as a program's own dispatch would before its `unsafe` calls): two
// `@target("avx2")` functions in a baseline file exchange a 256-bit vector
// by value (accepts equal keys), and the fused function rounds once
// where the baseline one rounds twice.

import std::io

@no_inline
@target("avx2")
fn scale(v: __builtin_f32x8, k: f32) -> __builtin_f32x8 {
    return v * __builtin_simd_splat<__builtin_f32x8>(k)
}

@no_inline
@target("avx2")
fn kernel(n: f32) -> f32 {
    var v = __builtin_simd_splat<__builtin_f32x8>(n)
    var r = scale(v, 3.0)
    return r[0] + r[7]
}

@no_inline
@target("avx2,fma")
fn fused(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

@no_inline
fn unfused(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

fn main(argc: i32) -> i32 {
    var n = argc as f64
    // CHECK: lanes 6
    io::println(f"lanes {unsafe kernel(argc as f32)}")
    // CHECK: fused 5.551115123125783e-17
    io::println(f"fused {unsafe fused(0.1 * n, 10.0 * n, -1.0 * n)}")
    // CHECK: unfused 0
    io::println(f"unfused {unfused(0.1 * n, 10.0 * n, -1.0 * n)}")
    return 0
}
