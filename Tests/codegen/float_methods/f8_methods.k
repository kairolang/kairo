// `f8e4m3` and `f8e5m2` have every method the other floats have
// (num/f8_ext.k): to_bits, sqrt, fma, abs, copysign and the is_* checks. All
// 256 encodings of each format are checked against the value widened to f32,
// which is exact, and sqrt and fma against an independent computation: the
// f64 square root, and the f128 software engine's fused multiply-add, each
// rounded once to the format. A NaN matches any NaN: the hardware or the
// engine picks the payload.

import std::io

// ---- f8e4m3 ----------------------------------------------------------------

fn mk_e4(b: u32) -> f8e4m3 { return __builtin_bitcast<f8e4m3, u8>(b as u8) }

fn same_e4(a: f8e4m3, b: f8e4m3) -> bool {
    if a.is_nan() || b.is_nan() {
        return a.is_nan() && b.is_nan()
    }

    return a.to_bits() == b.to_bits()
}

// Each method against what the value widened to f32 (exact) says, for all 256 encodings.
fn classify_e4() -> i32 {
    var bad = 0
    for var b: u32 = 0; b < 256; ++b {
        var v = mk_e4(b)
        var w = v as f32
        if v.to_bits() != (b as u8) { ++bad }
        if v.is_nan() != w.is_nan() { ++bad }
        if v.is_infinite() != w.is_infinite() { ++bad }
        if v.is_finite() != w.is_finite() { ++bad }
        if v.is_zero() != w.is_zero() { ++bad }
        if v.is_sign_negative() != ((b & 0x80) != 0) { ++bad }
        var nonzero = w.is_finite() && !w.is_zero()
        if v.is_subnormal() != (nonzero && w.abs() < 0.015625) { ++bad }
        if v.is_normal() != (nonzero && !(w.abs() < 0.015625)) { ++bad }
        var a = v.abs()
        if a.to_bits() != ((b & 0x7f) as u8) { ++bad }
        if !w.is_nan() && (a as f32) != w.abs() { ++bad }
        for var c: u32 = 0; c < 256; ++c {
            var s = mk_e4(c)
            var r = v.copysign(s)
            if r.to_bits() != (((b & 0x7f) | (c & 0x80)) as u8) { ++bad }
            if !w.is_nan() && !s.is_nan() && (r as f32) != w.copysign(s) { ++bad }
            if v.is_unordered(s) != w.is_unordered(s) { ++bad }
        }
    }

    return bad
}

// sqrt against the f64 square root rounded once to the format.
fn sqrt_e4() -> i32 {
    var bad = 0
    for var b: u32 = 0; b < 256; ++b {
        var v = mk_e4(b)
        var d = v as f64
        var want = d.sqrt() as f8e4m3
        if !same_e4(v.sqrt(), want) { ++bad }
    }

    return bad
}

// fma against the f128 engine: the exact result, rounded once to the format.
fn fma_one_e4(a: f8e4m3, b: f8e4m3, c: f8e4m3) -> bool {
    var x = a as f128
    var want = x.fma(b as f128, c as f128) as f8e4m3
    return same_e4(a.fma(b, c), want)
}

fn fma_e4() -> i32 {
    var bad = 0
    var st: u64 = 88172645463325252
    for var i: i32 = 0; i < 60000; ++i {
        st = st ^ st << 13
        st = st ^ st >> 7
        st = st ^ st << 17
        if !fma_one_e4(mk_e4((st & 0xff) as u32), mk_e4((st >> 8 & 0xff) as u32), mk_e4((st >> 16 & 0xff) as u32)) { ++bad }
    }

    // Every product with a few addends: zeros, the extremes, one.
    var cs: [u32] = [0x00, 0x80, 0x01, 0x81, 0x7e, 0xfe, 0x7b, 0x7f, 0xff, 0x38]
    for var a: u32 = 0; a < 256; ++a {
        for var b: u32 = 0; b < 256; ++b {
            for c in cs {
                if !fma_one_e4(mk_e4(a), mk_e4(b), mk_e4(c)) { ++bad }
            }
        }
    }

    return bad
}

// ---- f8e5m2 ----------------------------------------------------------------

fn mk_e5(b: u32) -> f8e5m2 { return __builtin_bitcast<f8e5m2, u8>(b as u8) }

fn same_e5(a: f8e5m2, b: f8e5m2) -> bool {
    if a.is_nan() || b.is_nan() {
        return a.is_nan() && b.is_nan()
    }

    return a.to_bits() == b.to_bits()
}

// Each method against what the value widened to f32 (exact) says, for all 256 encodings.
fn classify_e5() -> i32 {
    var bad = 0
    for var b: u32 = 0; b < 256; ++b {
        var v = mk_e5(b)
        var w = v as f32
        if v.to_bits() != (b as u8) { ++bad }
        if v.is_nan() != w.is_nan() { ++bad }
        if v.is_infinite() != w.is_infinite() { ++bad }
        if v.is_finite() != w.is_finite() { ++bad }
        if v.is_zero() != w.is_zero() { ++bad }
        if v.is_sign_negative() != ((b & 0x80) != 0) { ++bad }
        var nonzero = w.is_finite() && !w.is_zero()
        if v.is_subnormal() != (nonzero && w.abs() < 0.00006103515625) { ++bad }
        if v.is_normal() != (nonzero && !(w.abs() < 0.00006103515625)) { ++bad }
        var a = v.abs()
        if a.to_bits() != ((b & 0x7f) as u8) { ++bad }
        if !w.is_nan() && (a as f32) != w.abs() { ++bad }
        for var c: u32 = 0; c < 256; ++c {
            var s = mk_e5(c)
            var r = v.copysign(s)
            if r.to_bits() != (((b & 0x7f) | (c & 0x80)) as u8) { ++bad }
            if !w.is_nan() && !s.is_nan() && (r as f32) != w.copysign(s) { ++bad }
            if v.is_unordered(s) != w.is_unordered(s) { ++bad }
        }
    }

    return bad
}

// sqrt against the f64 square root rounded once to the format.
fn sqrt_e5() -> i32 {
    var bad = 0
    for var b: u32 = 0; b < 256; ++b {
        var v = mk_e5(b)
        var d = v as f64
        var want = d.sqrt() as f8e5m2
        if !same_e5(v.sqrt(), want) { ++bad }
    }

    return bad
}

// fma against the f128 engine: the exact result, rounded once to the format.
fn fma_one_e5(a: f8e5m2, b: f8e5m2, c: f8e5m2) -> bool {
    var x = a as f128
    var want = x.fma(b as f128, c as f128) as f8e5m2
    return same_e5(a.fma(b, c), want)
}

fn fma_e5() -> i32 {
    var bad = 0
    var st: u64 = 88172645463325252
    for var i: i32 = 0; i < 60000; ++i {
        st = st ^ st << 13
        st = st ^ st >> 7
        st = st ^ st << 17
        if !fma_one_e5(mk_e5((st & 0xff) as u32), mk_e5((st >> 8 & 0xff) as u32), mk_e5((st >> 16 & 0xff) as u32)) { ++bad }
    }

    // Every product with a few addends: zeros, the extremes, one.
    var cs: [u32] = [0x00, 0x80, 0x01, 0x81, 0x7e, 0xfe, 0x7b, 0x7f, 0xff, 0x3c]
    for var a: u32 = 0; a < 256; ++a {
        for var b: u32 = 0; b < 256; ++b {
            for c in cs {
                if !fma_one_e5(mk_e5(a), mk_e5(b), mk_e5(c)) { ++bad }
            }
        }
    }

    return bad
}

fn main() -> i32 {
    var x: f8e4m3 = -2.0
    var y: f8e5m2 = -2.0
    io::println(f"bits {x.to_bits():x} {y.to_bits():x} {x.abs().to_bits():x} {y.copysign(1.0).to_bits():x}")
    io::println(f"e4m3 max {f8e4m3::MAX.to_bits():x} nan {f8e4m3::NAN.is_nan()} {f8e4m3::NAN.is_finite()} {f8e4m3::MAX.is_normal()} {f8e4m3::MIN_POSITIVE.is_normal()}")
    io::println(f"e5m2 max {f8e5m2::MAX.to_bits():x} inf {f8e5m2::INFINITY.is_infinite()} {f8e5m2::INFINITY.is_finite()} {f8e5m2::NAN.is_nan()} {f8e5m2::MIN_POSITIVE.is_normal()}")
    io::println(f"e4m3 classify {classify_e4()} sqrt {sqrt_e4()} fma {fma_e4()}")
    io::println(f"e5m2 classify {classify_e5()} sqrt {sqrt_e5()} fma {fma_e5()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: bits c0 c0 40 40
// CHECK-NEXT: e4m3 max 7e nan true false true true
// CHECK-NEXT: e5m2 max 7b inf true false true true
// CHECK-NEXT: e4m3 classify 0 sqrt 0 fma 0
// CHECK-NEXT: e5m2 classify 0 sqrt 0 fma 0
