// __builtin_sqrtf128 and __builtin_fmaf128 on targets whose long double is not
// binary128. The backend calls the *f128 C functions there (sqrtf128, fmaf128),
// not sqrtl / fmal, which take an x87 value: x86_64 musl returned its operand
// unchanged, i686 musl crashed. The operands come out of a table, so nothing
// folds at compile time. Expected bits are exact: the square roots of perfect
// squares, 2 rounded to nearest even, and the fma whose single rounding keeps
// -2^-224 where a multiply and an add give 0.

import std::io

fn f_(hi: u64, lo: u64) -> f128 {
    return __builtin_bitcast<f128, u128>((hi as u128) << 64 | lo as u128)
}

fn bits_(x: f128) -> u128 {
    return __builtin_bitcast<u128, f128>(x)
}

fn want_(hi: u64, lo: u64) -> u128 {
    return (hi as u128) << 64 | lo as u128
}

fn main() -> i32 {
    var bad = 0
    var n   = SQRT_CASES.size() / 4
    for var i: usize = 0; i < n; ++i {
        var t   = i * 4
        var got = bits_(__builtin_sqrtf128(f_(SQRT_CASES[t], SQRT_CASES[t + 1])))
        if got != want_(SQRT_CASES[t + 2], SQRT_CASES[t + 3]) {
            io::println(f"sqrt case {i}: got {got:x}")
            bad += 1
        }
    }

    io::println(f"sqrt {n} mismatches {bad}")

    bad = 0
    n   = FMA_CASES.size() / 8
    for var i: usize = 0; i < n; ++i {
        var t   = i * 8
        var a   = f_(FMA_CASES[t], FMA_CASES[t + 1])
        var b   = f_(FMA_CASES[t + 2], FMA_CASES[t + 3])
        var c   = f_(FMA_CASES[t + 4], FMA_CASES[t + 5])
        var got = bits_(__builtin_fmaf128(a, b, c))
        if got != want_(FMA_CASES[t + 6], FMA_CASES[t + 7]) {
            io::println(f"fma case {i}: got {got:x}")
            bad += 1
        }
    }

    io::println(f"fma {n} mismatches {bad}")
    return bad
}

// operand hi, lo, then result hi, lo
static const SQRT_CASES: [u64; 20] = [
    0x3fff000000000000, 0x0000000000000000, 0x3fff000000000000, 0x0000000000000000, // 1
    0x4001000000000000, 0x0000000000000000, 0x4000000000000000, 0x0000000000000000, // 4 -> 2
    0x3ffd000000000000, 0x0000000000000000, 0x3ffe000000000000, 0x0000000000000000, // 1/4 -> 1/2
    0x4000000000000000, 0x0000000000000000, 0x3fff6a09e667f3bc, 0xc908b2fb1366ea95, // 2
    0x4000800000000000, 0x0000000000000000, 0x3fffbb67ae8584ca, 0xa73b25742d7078b8, // 3
]

// a, b, c, then a * b + c
static const FMA_CASES: [u64; 24] = [
    0x4000000000000000, 0x0000000000000000, 0x4000000000000000, 0x0000000000000000,
    0x4000000000000000, 0x0000000000000000, 0x4001800000000000, 0x0000000000000000, // 2 * 2 + 2 = 6
    0x3fff000000000000, 0x0000000000000001, 0x3ffeffffffffffff, 0xfffffffffffffffe,
    0xbfff000000000000, 0x0000000000000000, 0xbf1f000000000000, 0x0000000000000000, // (1 + e)(1 - e) - 1 = -e^2
    0x3fff800000000000, 0x0000000000000000, 0x4000000000000000, 0x0000000000000000,
    0x3fff000000000000, 0x0000000000000000, 0x4001000000000000, 0x0000000000000000, // 1.5 * 2 + 1 = 4
]

// --- lit wiring ---
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -f %t.exe %t.x86
// RUN: %kairo %s --target=x86_64-linux-musl -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %if sysroot-i686-linux-musl && run-i686-linux-musl %{ %kairo %s --target=i686-linux-musl -o %t.x86 && %t.x86 | %FileCheck %s %}
// CHECK: sqrt 5 mismatches 0
// CHECK: fma 3 mismatches 0
