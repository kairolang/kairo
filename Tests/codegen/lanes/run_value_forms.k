// RUN: rm -f %t.exe %t3.exe %t4.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O1 --mcpu=haswell -o %t3.exe
// RUN: if grep -qw avx2 /proc/cpuinfo && grep -qw fma /proc/cpuinfo; then %t3.exe | %FileCheck %s; fi
// RUN: %kairo %s -O2 --mcpu=skylake-avx512 -o %t4.exe
// RUN: if grep -qw avx512f /proc/cpuinfo; then %t4.exe | %FileCheck %s; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// The lane value forms at run time, each lane against the scalar
// definitions: the same text at the baseline level (fma
// by the software path), optimised, and at two levels where the
// instructions exist (the RUN lines check the CPU first). Every operand
// comes through a parameter, so nothing is folded before the run-time form
// runs. A NaN result is checked only as a NaN: which NaN is not promised.

import std::io

fn b32(x: f32) -> u32 {
    return __builtin_bitcast<u32, f32>(x)
}

fn b64(x: f64) -> u64 {
    return __builtin_bitcast<u64, f64>(x)
}

fn f32of(b: u32) -> f32 {
    return __builtin_bitcast<f32, u32>(b)
}

fn f64of(b: u64) -> f64 {
    return __builtin_bitcast<f64, u64>(b)
}

/// A lane as the test reads it: `nan`, else its bits.
fn s32(x: f32) -> string {
    if x != x {
        return "nan"
    }

    return f"{b32(x):#x}"
}

fn s64(x: f64) -> string {
    if x != x {
        return "nan"
    }

    return f"{b64(x):#x}"
}

fn f4(v: __builtin_f32x4) -> string {
    return f"{s32(v[0])} {s32(v[1])} {s32(v[2])} {s32(v[3])}"
}

fn d2(v: __builtin_f64x2) -> string {
    return f"{s64(v[0])} {s64(v[1])}"
}

fn ints(a8: __builtin_i8x16, b8: __builtin_i8x16, ua: __builtin_u8x16, ub: __builtin_u8x16,
        a16: __builtin_i16x8, hu: __builtin_u16x8, a32: __builtin_i32x8, u32v: __builtin_u32x4,
        a64: __builtin_i64x2, u64v: __builtin_u64x4, w: __builtin_u8x64) {
    // `i8` orders -1 below 1, MIN below everything; `u8` orders 0xFF above 0x01.
    var mn = __builtin_simd_min(a8, b8)
    var mx = __builtin_simd_max(a8, b8)
    // CHECK: i8 min -128 -1 0 -1 max 127 1 0 1
    io::println(f"i8 min {mn[0]} {mn[1]} {mn[2]} {mn[3]} max {mx[0]} {mx[1]} {mx[2]} {mx[3]}")
    var um = __builtin_simd_min(ua, ub)
    var ux = __builtin_simd_max<__builtin_u8x16>(ua, ub)
    // CHECK: u8 min 1 0 max 255 128
    io::println(f"u8 min {um[0]} {um[1]} max {ux[0]} {ux[1]}")
    var m16 = __builtin_simd_min(a16, -a16)
    var x16 = __builtin_simd_max(hu, hu - hu)
    // CHECK: i16 -32768 -5 u16 65535 0
    io::println(f"i16 {m16[0]} {m16[1]} u16 {x16[0]} {x16[1]}")
    var m32 = __builtin_simd_min(a32, -a32)
    // CHECK: i32x8 -2147483648 -7 -2147483647
    io::println(f"i32x8 {m32[0]} {m32[1]} {m32[7]}")
    var mu = __builtin_simd_max(u32v, u32v + u32v)
    // CHECK: u32 4294967295 2
    io::println(f"u32 {mu[0]} {mu[1]}")
    var m64 = __builtin_simd_min(a64, -a64)
    var x64 = __builtin_simd_max(u64v, u64v - u64v)
    // CHECK: i64 -9223372036854775808 -3 u64 18446744073709551615
    io::println(f"i64 {m64[0]} {m64[1]} u64 {x64[0]}")
    var wm = __builtin_simd_max(w, w + w)
    // CHECK: u8x64 254 255 0
    io::println(f"u8x64 {wm[0]} {wm[63]} {wm[1]}")
    // `abs` of MIN is MIN: the scalar `-` wraps.
    var ab8 = __builtin_simd_abs(a8)
    var ab16 = __builtin_simd_abs(a16)
    var ab32 = __builtin_simd_abs(a32)
    var ab64 = __builtin_simd_abs(a64)
    // CHECK: abs -128 127 1 0 -32768 5 -2147483648 7 -9223372036854775808 3
    io::println(f"abs {ab8[0]} {ab8[4]} {ab8[1]} {ab8[2]} {ab16[0]} {ab16[1]} {ab32[0]} {ab32[1]} {ab64[0]} {ab64[1]}")
}

fn floats(n: __builtin_f32x4, s: __builtin_f32x4, z: __builtin_f32x4, d: __builtin_f64x2, e: __builtin_f64x2) {
    // n holds a quiet NaN, a signaling NaN, -inf and a subnormal; s holds 1.0
    // in every lane. Any NaN operand gives a NaN; the subnormal is the min.
    // CHECK: fmin nan nan 0xff800000 0x1
    io::println("fmin " + f4(__builtin_simd_min(n, s)))
    // CHECK: fmax nan nan 0x3f800000 0x3f800000
    io::println("fmax " + f4(__builtin_simd_max(s, n)))
    // CHECK: fmin2 nan nan 0xff800000 0x1
    io::println("fmin2 " + f4(__builtin_simd_min(n, n)))
    // z is (-0.0, +0.0, +inf, 2.0); its reverse is (2.0, +inf, +0.0, -0.0).
    var r = __builtin_simd_shuffle<__builtin_f32x4>(z, z, [3, 2, 1, 0])
    // CHECK: zmin 0x80000000 0x80000000 0x40000000 0x40000000
    io::println("zmin " + f4(__builtin_simd_min(z, __builtin_simd_shuffle<__builtin_f32x4>(z, z, [1, 0, 3, 2]))))
    // CHECK: zmax 0x0 0x0 0x7f800000 0x7f800000
    io::println("zmax " + f4(__builtin_simd_max(z, __builtin_simd_shuffle<__builtin_f32x4>(z, z, [1, 0, 3, 2]))))
    // CHECK: rmin 0x80000000 0x0 0x0 0x80000000
    io::println("rmin " + f4(__builtin_simd_min(z, r)))
    // d is (-0.0, NaN), e is (+0.0, 1.0).
    // CHECK: dmin 0x8000000000000000 nan dmax 0x0 nan
    io::println("dmin " + d2(__builtin_simd_min(d, e)) + " dmax " + d2(__builtin_simd_max(e, d)))
    // `abs` clears the sign bit and keeps a NaN's payload.
    var p: __builtin_f32x4 = [-0.0, -1.0 / 0.0, f32of(0xFFC00123), 2.0]
    var pa = __builtin_simd_abs(p)
    // CHECK: fabs 0x0 0x7f800000 0x7fc00123 0x40000000
    io::println(f"fabs {b32(pa[0]):#x} {b32(pa[1]):#x} {b32(pa[2]):#x} {b32(pa[3]):#x}")
}

fn roots(a: __builtin_f32x4, b: __builtin_f32x4, c: __builtin_f64x2, e: __builtin_f64x2) {
    // a: +0, -0, +inf, the smallest subnormal; b: -inf, -1, NaN, 2.0.
    // CHECK: sqrt 0x0 0x80000000 0x7f800000 0x1a3504f3
    io::println("sqrt " + f4(__builtin_simd_sqrt(a)))
    // CHECK: sqrt nan nan nan 0x3fb504f3
    io::println("sqrt " + f4(__builtin_simd_sqrt<__builtin_f32x4>(b)))
    // c: the smallest subnormal, 2.0; e: 3.0, -0.0.
    // CHECK: dsqrt 0x1e60000000000000 0x3ff6a09e667f3bcd 0x3ffbb67ae8584caa 0x8000000000000000
    io::println("dsqrt " + d2(__builtin_simd_sqrt(c)) + " " + d2(__builtin_simd_sqrt(e)))
}

fn fused(a: __builtin_f64x2, b: __builtin_f64x2, c: __builtin_f64x2, x: __builtin_f32x4, y: __builtin_f32x4, z: __builtin_f32x4) {
    // (0.1, MAX) * (10, 2) + (-1, -MAX): 2^-54 and MAX, one rounding each.
    // CHECK: dfma 0x3c90000000000000 0x7fefffffffffffff
    io::println("dfma " + d2(__builtin_simd_fma(a, b, c)))
    // CHECK: ffma 0x32800000 0x7f7fffff 0x0 0x80000000
    io::println("ffma " + f4(__builtin_simd_fma(x, y, z)))
    // inf * 0 + 1, 1 * inf + -inf, a NaN operand, a product that overflows.
    var i1: __builtin_f32x4 = [1.0 / 0.0, 1.0, 0.0 / 0.0, 3.0e38]
    var i2: __builtin_f32x4 = [0.0, 1.0 / 0.0, 1.0, 10.0]
    var i3: __builtin_f32x4 = [1.0, -1.0 / 0.0, 1.0, 0.0]
    // CHECK: fspecial nan nan nan 0x7f800000
    io::println("fspecial " + f4(__builtin_simd_fma(i1, i2, i3)))
    // Subnormal results, rounded once from the exact value: 2^-137 + 2^-149,
    // -(2^-126) + 2^-149, (2^-126 + 2^-149) / 2 (a tie, to even), and
    // 1 + 2^-24 (a tie, to even).
    var t1: __builtin_f32x4 = [f32of(0x00800000), f32of(0x00800000), f32of(0x00800001), 1.0]
    var t2: __builtin_f32x4 = [f32of(0x3a000000), -1.0, 0.5, 1.0]
    var t3: __builtin_f32x4 = [f32of(0x00000001), f32of(0x00000001), 0.0, f32of(0x33800000)]
    // CHECK: fsub 0x1001 0x807fffff 0x400000 0x3f800000
    io::println("fsub " + f4(__builtin_simd_fma(t1, t2, t3)))
}

fn reductions(u: __builtin_u8x16, p: __builtin_i32x4, s8: __builtin_i8x16, f: __builtin_f32x4, g: __builtin_f32x8,
              m: __builtin_f32x4, d4: __builtin_f64x4, d8: __builtin_f64x8, h: __builtin_f32x16) {
    // Sixteen 255s sum to 240 in u8; the product wraps modulo 2^32.
    // CHECK: radd 240 1410065408
    io::println(f"radd {__builtin_simd_reduce_add(u)} {__builtin_simd_reduce_mul(p)}")
    // CHECK: rext -128 127 128 0
    io::println(f"rext {__builtin_simd_reduce_min(s8)} {__builtin_simd_reduce_max(s8)} {__builtin_simd_reduce_max(s8 as __builtin_u8x16)} {__builtin_simd_reduce_min(s8 as __builtin_u8x16)}")
    // CHECK: rbits 0 255 4
    io::println(f"rbits {__builtin_simd_reduce_and(u - u)} {__builtin_simd_reduce_or(u)} {__builtin_simd_reduce_xor(p - p + __builtin_simd_shuffle<__builtin_i32x4>(p, p, [3, 3, 3, 3]) + [0, 1, 2, 3])}")
    // The reduction tree: (l0 + l2) + (l1 + l3).
    // CHECK: rtree 2 6 1
    io::println(f"rtree {__builtin_simd_reduce_add(f)} {__builtin_simd_reduce_add(g)} {__builtin_simd_reduce_mul(m)}")
    // CHECK: rtree64 2 6
    io::println(f"rtree64 {__builtin_simd_reduce_add(d4)} {__builtin_simd_reduce_add(d8)}")
    // CHECK: rtree16 3
    io::println(f"rtree16 {__builtin_simd_reduce_add(h)}")
    var nz: __builtin_f32x4 = [-0.0, -0.0, -0.0, -0.0]
    var pz = __builtin_simd_shuffle<__builtin_f32x4>(nz, nz - nz, [0, 1, 6, 3])
    var inf: __builtin_f32x4 = [1.0 / 0.0, 1.0, -1.0 / 0.0, 1.0]
    // CHECK: rzero 0x80000000 0x0 nan
    io::println(f"rzero {b32(__builtin_simd_reduce_add(nz)):#x} {b32(__builtin_simd_reduce_add(pz)):#x} {s32(__builtin_simd_reduce_add(inf))}")
    var mz: __builtin_f32x4 = [3.0, -0.0, 0.0, 5.0]
    // CHECK: rminmax 0x80000000 0x40a00000 0x80000000
    io::println(f"rminmax {b32(__builtin_simd_reduce_min(mz)):#x} {b32(__builtin_simd_reduce_max(mz)):#x} {b32(__builtin_simd_reduce_min(nz)):#x}")
    var big: __builtin_f32x4 = [0.0, -0.0, 0.0, -0.0]
    // CHECK: rmaxz 0x0
    io::println(f"rmaxz {b32(__builtin_simd_reduce_max(big)):#x}")
    for var i: i32 = 0; i < 4; ++i {
        var nan_at = mz
        nan_at[i] = 0.0 / 0.0
        // CHECK-COUNT-4: rnan nan nan nan
        io::println(f"rnan {s32(__builtin_simd_reduce_min(nan_at))} {s32(__builtin_simd_reduce_max(nan_at))} {s32(__builtin_simd_reduce_add(nan_at))}")
    }
}

fn shuffles(a: __builtin_f32x4, b: __builtin_f32x4, c: __builtin_i8x16, m: __builtin_m32x4) {
    // CHECK: same 1 2 3 4 rev 4 3 2 1
    var id = __builtin_simd_shuffle<__builtin_f32x4>(a, b, [0, 1, 2, 3])
    var rv = __builtin_simd_shuffle<__builtin_f32x4>(a, b, [3, 2, 1, 0])
    io::println(f"same {id[0]} {id[1]} {id[2]} {id[3]} rev {rv[0]} {rv[1]} {rv[2]} {rv[3]}")
    var il = __builtin_simd_shuffle<__builtin_f32x4>(a, b, [0, 4, 1, 5])
    var bc = __builtin_simd_shuffle<__builtin_f32x4>(a, b, [2, 2, 2, 2])
    var fb = __builtin_simd_shuffle<__builtin_f32x4>(a, b, [7, 6, 5, 4])
    // CHECK: ilv 1 10 2 20 bc 3 3 from_b 40 30 20 10
    io::println(f"ilv {il[0]} {il[1]} {il[2]} {il[3]} bc {bc[0]} {bc[3]} from_b {fb[0]} {fb[1]} {fb[2]} {fb[3]}")
    var wide = __builtin_simd_shuffle<__builtin_f32x8>(a, b, [0, 1, 2, 3, 4, 5, 6, 7])
    var up = __builtin_simd_shuffle<__builtin_f32x4>(wide, wide, [4, 5, 6, 7])
    // CHECK: widen 1 40 upper 10 40
    io::println(f"widen {wide[0]} {wide[7]} upper {up[0]} {up[3]}")
    var x64 = __builtin_simd_shuffle<__builtin_i8x64>(c, c - c, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 31, 30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
    // CHECK: i8x64 0 15 0 0 15 1
    io::println(f"i8x64 {x64[0]} {x64[15]} {x64[16]} {x64[32]} {x64[48]} {x64[62]}")
    var mw = __builtin_simd_shuffle<__builtin_m32x8>(m, m, [0, 1, 2, 3, 3, 2, 1, 0])
    // CHECK: mask 1 0 1 0 0 1 0 1
    io::println(f"mask {__builtin_simd_bitmask(mw) & 1} {(__builtin_simd_bitmask(mw) >> 1) & 1} {(__builtin_simd_bitmask(mw) >> 2) & 1} {(__builtin_simd_bitmask(mw) >> 3) & 1} {(__builtin_simd_bitmask(mw) >> 4) & 1} {(__builtin_simd_bitmask(mw) >> 5) & 1} {(__builtin_simd_bitmask(mw) >> 6) & 1} {(__builtin_simd_bitmask(mw) >> 7) & 1}")
}

fn lookups(t: __builtin_u8x16, ix: __builtin_u8x16, st: __builtin_i16x8, sx: __builtin_i16x8, ft: __builtin_f32x4, fx: __builtin_u32x4, dt: __builtin_f64x8, dx: __builtin_i64x8) {
    // Indices 15, 16, 0x7F, 0x80, 0x8F, 0x90, 0xFF, 0: past N gives 0.
    var l = __builtin_simd_lookup(t, ix)
    // CHECK: lu8 25 0 0 0 0 0 0 10
    io::println(f"lu8 {l[0]} {l[1]} {l[2]} {l[3]} {l[4]} {l[5]} {l[6]} {l[7]}")
    // A signed index is read unsigned: -1 and MIN are past N.
    var s = __builtin_simd_lookup(st, sx)
    var u = __builtin_simd_lookup(st, sx as __builtin_u16x8)
    // CHECK: li16 -8 0 0 -1 0 0 same true
    io::println(f"li16 {s[0]} {s[1]} {s[2]} {s[3]} {s[4]} {s[5]} same {__builtin_simd_all(s == u)}")
    // A float table: out of range is +0.0, a NaN lane comes back a NaN.
    var f = __builtin_simd_lookup(ft, fx)
    // CHECK: lf32 nan 0x0 0xc0000000 0x0
    io::println("lf32 " + f4(f))
    var d = __builtin_simd_lookup(dt, dx)
    // CHECK: lf64 0x401c000000000000 0x0 0x0
    io::println(f"lf64 {s64(d[0])} {s64(d[1])} {s64(d[2])}")
}

var trace: i32 = 0

fn traced(k: i32) -> __builtin_f32x4 {
    trace = trace * 10 + k
    return __builtin_simd_splat<__builtin_f32x4>(k as f32)
}

fn order() {
    // Each argument once, left to right, used or not.
    var a = __builtin_simd_fma(traced(1), traced(2), traced(3))
    var s = __builtin_simd_shuffle<__builtin_f32x4>(traced(4), traced(5), [0, 1, 2, 3])
    var l = __builtin_simd_lookup(traced(6), traced(7) as __builtin_u32x4)
    // CHECK: order 1234567 5 4 0
    io::println(f"order {trace} {a[0]} {s[0]} {l[0]}")
}

fn main() -> i32 {
    var a8: __builtin_i8x16 = [-128, -1, 0, -1, 127, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var b8: __builtin_i8x16 = [127, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var ua: __builtin_u8x16 = [0xFF, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var ub: __builtin_u8x16 = [0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var a16: __builtin_i16x8 = [-32768, 5, 0, 0, 0, 0, 0, 0]
    var hu: __builtin_u16x8 = [65535, 0, 0, 0, 0, 0, 0, 0]
    var a32: __builtin_i32x8 = [-2147483648, 7, 0, 0, 0, 0, 0, 2147483647]
    var u32v: __builtin_u32x4 = [0xFFFFFFFF, 1, 0, 0]
    var a64: __builtin_i64x2 = [-9223372036854775807 - 1, 3]
    var u64v: __builtin_u64x4 = [0xFFFFFFFFFFFFFFFF, 0, 0, 0]
    var w = __builtin_simd_splat<__builtin_u8x64>(0)
    w[0] = 127
    w[63] = 255
    ints(a8, b8, ua, ub, a16, hu, a32, u32v, a64, u64v, w)
    var n: __builtin_f32x4 = [0.0 / 0.0, f32of(0x7F800001), -1.0 / 0.0, f32of(0x00000001)]
    var one = __builtin_simd_splat<__builtin_f32x4>(1.0)
    var z: __builtin_f32x4 = [-0.0, 0.0, 1.0 / 0.0, 2.0]
    var d: __builtin_f64x2 = [-0.0, 0.0 / 0.0]
    var e: __builtin_f64x2 = [0.0, 1.0]
    floats(n, one, z, d, e)
    var ra: __builtin_f32x4 = [0.0, -0.0, 1.0 / 0.0, f32of(0x00000001)]
    var rb: __builtin_f32x4 = [-1.0 / 0.0, -1.0, 0.0 / 0.0, 2.0]
    var rc: __builtin_f64x2 = [f64of(0x1), 2.0]
    var re: __builtin_f64x2 = [3.0, -0.0]
    roots(ra, rb, rc, re)
    var fa: __builtin_f64x2 = [0.1, f64of(0x7FEFFFFFFFFFFFFF)]
    var fb: __builtin_f64x2 = [10.0, 2.0]
    var fc: __builtin_f64x2 = [-1.0, -f64of(0x7FEFFFFFFFFFFFFF)]
    var x: __builtin_f32x4 = [0.1, f32of(0x7F7FFFFF), 1.0, -0.0]
    var y: __builtin_f32x4 = [10.0, 2.0, 1.0, 1.0]
    var zz: __builtin_f32x4 = [-1.0, -f32of(0x7F7FFFFF), -1.0, -0.0]
    fused(fa, fb, fc, x, y, zz)
    var u = __builtin_simd_splat<__builtin_u8x16>(255)
    var p: __builtin_i32x4 = [100000, 100000, 1, 1]
    var s8: __builtin_i8x16 = [-128, 127, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var f: __builtin_f32x4 = [1e30, 1.0, -1e30, 1.0]
    var g: __builtin_f32x8 = [1e30, 1.0, 1.0, 1.0, -1e30, 1.0, 1.0, 1.0]
    var m: __builtin_f32x4 = [1e30, 1e30, 1e-30, 1e-30]
    var d4: __builtin_f64x4 = [1e300, 1.0, -1e300, 1.0]
    var d8: __builtin_f64x8 = [1e300, 1.0, 1.0, 1.0, -1e300, 1.0, 1.0, 1.0]
    var h = __builtin_simd_splat<__builtin_f32x16>(0.0)
    h[0] = 1e30
    h[1] = 1.0
    h[8] = -1e30
    h[9] = 1.0
    h[4] = 1.0
    reductions(u, p, s8, f, g, m, d4, d8, h)
    var sa: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var sb: __builtin_f32x4 = [10.0, 20.0, 30.0, 40.0]
    var c: __builtin_i8x16 = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
    var mk: __builtin_m32x4 = [true, false, true, false]
    shuffles(sa, sb, c, mk)
    var t: __builtin_u8x16 = [10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25]
    var ix: __builtin_u8x16 = [15, 16, 0x7F, 0x80, 0x8F, 0x90, 0xFF, 0, 1, 2, 3, 4, 5, 6, 7, 8]
    var st: __builtin_i16x8 = [-1, -2, -3, -4, -5, -6, -7, -8]
    var sx: __builtin_i16x8 = [7, 8, 9, 0, -1, -32768, 32767, 1]
    var ft: __builtin_f32x4 = [0.0 / 0.0, -2.0, 3.0, 4.0]
    var fx: __builtin_u32x4 = [0, 4, 1, 0xFFFFFFFF]
    var dt: __builtin_f64x8 = [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0]
    var dx: __builtin_i64x8 = [7, 8, -1, 0, 0, 0, 0, 0]
    lookups(t, ix, st, sx, ft, fx, dt, dx)
    order()
    return 0
}
