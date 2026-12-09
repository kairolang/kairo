// RUN: rm -f %t.exe %t.arm %t.x86 %t.rv %t.a64
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %if run-armv7-linux-musl %{ %kairo %s -o %t.arm --target=armv7-linux-musleabihf && %t.arm | %FileCheck %s %}
// RUN: %if run-i686-linux-musl %{ %kairo %s -o %t.x86 --target=i686-linux-musl && %t.x86 | %FileCheck %s %}
// RUN: %if run-riscv64-linux-musl %{ %kairo %s -o %t.rv --target=riscv64-linux-musl && %t.rv | %FileCheck %s %}
// RUN: %if run-aarch64-linux-musl %{ %kairo %s -o %t.a64 --target=aarch64-linux-musl && %t.a64 | %FileCheck %s %}
// REQUIRES: default-sysroot
//
// `__builtin_simd_fma` and `__builtin_simd_sqrt` are correctly rounded on
// every target: lane for lane they equal the scalar `fma` and
// `sqrt` of the C library, which glibc and musl compute correctly rounded,
// whether the form took the instruction or the software path
// (x86-64 baseline and i686 for `fma`, 32-bit ARM for both). Random bit
// patterns, operands with close exponents (cancellation), and operands
// near the subnormal range; a NaN is compared as a NaN.

import std::io

var seed: u64 = 0x9E3779B97F4A7C15

fn next() -> u64 {
    seed ^= seed << 13
    seed ^= seed >> 7
    seed ^= seed << 17
    return seed
}

/// A double with a random sign and mantissa and an exponent in
/// `lo .. lo + span`.
fn near(lo: u64, span: u64) -> f64 {
    var r = next()
    return __builtin_bitcast<f64, u64>((r & 0x800FFFFFFFFFFFFF) | (((lo + (r >> 52) % span) & 0x7FF) << 52))
}

fn nearf(lo: u32, span: u32) -> f32 {
    var r = next() as u32
    return __builtin_bitcast<f32, u32>((r & 0x807FFFFF) | (((lo + (r >> 23) % span) & 0xFF) << 23))
}

fn same64(a: f64, b: f64) -> bool {
    if a != a {
        return b != b
    }

    return __builtin_bitcast<u64, f64>(a) == __builtin_bitcast<u64, f64>(b)
}

fn same32(a: f32, b: f32) -> bool {
    if a != a {
        return b != b
    }

    return __builtin_bitcast<u32, f32>(a) == __builtin_bitcast<u32, f32>(b)
}

fn check64(x: f64, y: f64, z: f64) -> i32 {
    var a: __builtin_f64x2 = [x, z]
    var b: __builtin_f64x2 = [y, x]
    var c: __builtin_f64x2 = [z, y]
    var f = __builtin_simd_fma(a, b, c)
    var s = __builtin_simd_sqrt(a)
    if same64(f[0], x.fma(y, z)) && same64(f[1], z.fma(x, y)) && same64(s[0], x.sqrt()) && same64(s[1], z.sqrt()) {
        return 0
    }

    io::println(f"f64 mismatch {__builtin_bitcast<u64, f64>(x):#x} {__builtin_bitcast<u64, f64>(y):#x} {__builtin_bitcast<u64, f64>(z):#x}")
    return 1
}

fn check32(p: f32, q: f32, r: f32) -> i32 {
    var a: __builtin_f32x4 = [p, q, r, p]
    var b: __builtin_f32x4 = [q, r, p, r]
    var c: __builtin_f32x4 = [r, p, q, q]
    var f = __builtin_simd_fma(a, b, c)
    var s = __builtin_simd_sqrt(a)
    var bad = 0
    for var k: i32 = 0; k < 4; ++k {
        var ak = a[k]
        if !same32(f[k], ak.fma(b[k], c[k])) || !same32(s[k], ak.sqrt()) {
            bad = 1
        }
    }

    if bad != 0 {
        io::println(f"f32 mismatch {__builtin_bitcast<u32, f32>(p):#x} {__builtin_bitcast<u32, f32>(q):#x} {__builtin_bitcast<u32, f32>(r):#x}")
    }

    return bad
}

fn main() -> i32 {
    var bad = 0
    for var i: i32 = 0; i < 30000; ++i {
        bad += check64(__builtin_bitcast<f64, u64>(next()), __builtin_bitcast<f64, u64>(next()), __builtin_bitcast<f64, u64>(next()))
        var x = near(1000, 40)
        var y = near(1000, 40)
        bad += check64(x, y, -(x * y) + near(940, 60))
        bad += check64(near(0, 40), near(1000, 60), near(0, 3))
        bad += check32(__builtin_bitcast<f32, u32>(next() as u32), __builtin_bitcast<f32, u32>(next() as u32), __builtin_bitcast<f32, u32>(next() as u32))
        var p = nearf(120, 15)
        var q = nearf(120, 15)
        bad += check32(p, q, -(p * q) + nearf(100, 20))
        bad += check32(nearf(0, 20), nearf(100, 40), nearf(0, 3))
    }

    // CHECK: mismatches 0
    io::println(f"mismatches {bad}")
    return 0
}
