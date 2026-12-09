// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// Lane results at the edges, per width:
// wrapping `+ - *` on all eight integer lane types; IEEE float lanes
// (division by zero, NaN in every comparison, subnormals kept, `-` flips
// the sign bit of a NaN); shift counts taken modulo 32 for 8- and 16-bit
// lanes and modulo 64 for 64-bit lanes; float to integer saturating at
// each width, NaN giving 0; integer to float rounding to nearest even;
// masks of every width through any, all and bitmask (no bit above N); a
// mask and the integer vector of its shape are two types to an overload
// set and to a generic; a list literal ranks Converted, so an
// array parameter is the better match; operands, literal elements
// and form arguments are evaluated left to right; a lane operation
// contracts as the scalar one does.

import std::io

fn wrap() {
    var a: __builtin_i8x16 = __builtin_simd_splat<__builtin_i8x16>(127)
    var b: __builtin_u8x32 = __builtin_simd_splat<__builtin_u8x32>(255)
    var c: __builtin_i16x8 = __builtin_simd_splat<__builtin_i16x8>(-32768)
    var d: __builtin_u16x16 = __builtin_simd_splat<__builtin_u16x16>(0)
    var e: __builtin_i32x4 = __builtin_simd_splat<__builtin_i32x4>(2147483647)
    var f: __builtin_u32x8 = __builtin_simd_splat<__builtin_u32x8>(65536)
    var g: __builtin_i64x2 = __builtin_simd_splat<__builtin_i64x2>(-9223372036854775807 - 1)
    var h: __builtin_u64x4 = __builtin_simd_splat<__builtin_u64x4>(0)
    var one8 = __builtin_simd_splat<__builtin_i8x16>(1)
    var r1 = a + one8
    var r2 = b + b
    var r3 = c - __builtin_simd_splat<__builtin_i16x8>(1)
    var r4 = d - __builtin_simd_splat<__builtin_u16x16>(1)
    var r5 = e * __builtin_simd_splat<__builtin_i32x4>(2)
    var r6 = f * f
    var r7 = -g
    var r8 = h - __builtin_simd_splat<__builtin_u64x4>(1)
    // CHECK: wrap -128 254 32767 65535 -2 0 -9223372036854775808 18446744073709551615
    io::println(f"wrap {r1[15]} {r2[31]} {r3[7]} {r4[15]} {r5[3]} {r6[7]} {r7[1]} {r8[3]}")
}

fn floats(z: f32, zd: f64) {
    var one = __builtin_simd_splat<__builtin_f32x4>(1.0)
    var zero = __builtin_simd_splat<__builtin_f32x4>(z)
    var q = one / zero
    var nq = -one / zero
    var n = zero / zero
    // CHECK: div inf -inf true
    io::println(f"div {q[0]} {nq[1]} {n[2] != n[2]}")
    var lt = n < one
    var le = n <= one
    var gt = n > one
    var ge = n >= one
    var eq = n == n
    var ne = n != n
    // CHECK: nan false false false false false true
    io::println(f"nan {lt[0]} {le[1]} {gt[2]} {ge[3]} {eq[0]} {ne[1]}")
    var tiny = __builtin_bitcast<__builtin_f32x4, __builtin_u32x4>(__builtin_simd_splat<__builtin_u32x4>(1))
    var t2 = __builtin_bitcast<__builtin_u32x4, __builtin_f32x4>(tiny + tiny)
    var dt = __builtin_bitcast<__builtin_f64x2, __builtin_u64x2>(__builtin_simd_splat<__builtin_u64x2>(1))
    var d3 = __builtin_bitcast<__builtin_u64x2, __builtin_f64x2>(dt * __builtin_simd_splat<__builtin_f64x2>(3.0))
    // CHECK: subnormal 2 3
    io::println(f"subnormal {t2[0]} {d3[1]}")
    var dn: __builtin_f64x2 = [zd / zd, -0.0]
    var before = __builtin_bitcast<__builtin_u64x2, __builtin_f64x2>(dn)
    var after = __builtin_bitcast<__builtin_u64x2, __builtin_f64x2>(-dn)
    // CHECK: sign 9223372036854775808 9223372036854775808
    io::println(f"sign {before[0] ^ after[0]} {before[1] ^ after[1]}")
}

fn shifts(n: i32) {
    var v: __builtin_i64x2 = [1, -9223372036854775807 - 1]
    var u: __builtin_u64x2 = [1, 9223372036854775808]
    var a = v << n
    var b = v >> n
    var c = u >> n
    io::println(f"i64 {n} {a[0]} {b[1]} {c[1]}")
}

// CHECK: i64 63 -9223372036854775808 -1 1
// CHECK: i64 64 1 -9223372036854775808 9223372036854775808
// CHECK: i64 65 2 -4611686018427387904 4611686018427387904
fn shifts16() {
    var h = __builtin_simd_splat<__builtin_i16x8>(-32768)
    var hu = __builtin_simd_splat<__builtin_u16x8>(32768)
    var c: __builtin_i16x8 = [0, 15, 16, 31, 32, 33, -1, 40]
    var a = h >> c
    var b = hu >> c
    var d = h << c
    // CHECK: i16 sar -32768 -1 -1 -1 -32768 -16384 -1 -128
    io::println(f"i16 sar {a[0]} {a[1]} {a[2]} {a[3]} {a[4]} {a[5]} {a[6]} {a[7]}")
    // CHECK: u16 shr 32768 1 0 0 32768 16384 0 128
    io::println(f"u16 shr {b[0]} {b[1]} {b[2]} {b[3]} {b[4]} {b[5]} {b[6]} {b[7]}")
    // CHECK: i16 shl -32768 0 0 0 -32768 0 0 0
    io::println(f"i16 shl {d[0]} {d[1]} {d[2]} {d[3]} {d[4]} {d[5]} {d[6]} {d[7]}")
}

fn saturate(w: __builtin_f32x16, v: __builtin_f64x8) {
    var a = w as __builtin_i8x16
    var b = w as __builtin_u8x16
    var c = w as __builtin_i16x16
    // CHECK: i8 0 127 -128 127 127 -128 -128 0 -1 127 127
    io::println(f"i8 {a[0]} {a[1]} {a[2]} {a[3]} {a[4]} {a[5]} {a[6]} {a[7]} {a[8]} {a[9]} {a[10]}")
    // CHECK: u8 0 255 0 128 127 0 0 0 0 255 255
    io::println(f"u8 {b[0]} {b[1]} {b[2]} {b[3]} {b[4]} {b[5]} {b[6]} {b[7]} {b[8]} {b[9]} {b[10]}")
    // CHECK: i16 0 32767 -32768 128 127 -128 -129 0 -1 255 256
    io::println(f"i16 {c[0]} {c[1]} {c[2]} {c[3]} {c[4]} {c[5]} {c[6]} {c[7]} {c[8]} {c[9]} {c[10]}")
    var d = v as __builtin_i64x8
    var e = v as __builtin_u64x8
    var g = v as __builtin_u16x8
    // CHECK: i64 0 9223372036854775807 9223372036854774784 -9223372036854775808 -9223372036854775808 9223372036854775807 9223372036854775807 -1
    io::println(f"i64 {d[0]} {d[1]} {d[2]} {d[3]} {d[4]} {d[5]} {d[6]} {d[7]}")
    // CHECK: u64 0 9223372036854775808 9223372036854774784 0 0 18446744073709551615 18446744073709549568 0
    io::println(f"u64 {e[0]} {e[1]} {e[2]} {e[3]} {e[4]} {e[5]} {e[6]} {e[7]}")
    // CHECK: u16 0 65535 65535 0 0 65535 65535 0
    io::println(f"u16 {g[0]} {g[1]} {g[2]} {g[3]} {g[4]} {g[5]} {g[6]} {g[7]}")
}

fn rounding() {
    var i: __builtin_i32x4 = [16777217, 16777219, -16777217, 3]
    var f = i as __builtin_f32x4
    var l: __builtin_i64x2 = [9007199254740993, 9007199254740995]
    var d = l as __builtin_f64x2
    // CHECK: round 16777216 16777220 -16777216 9007199254740992 9007199254740996
    io::println(f"round {f[0] as i64} {f[1] as i64} {f[2] as i64} {d[0] as i64} {d[1] as i64}")
}

fn masks() {
    var t2 = __builtin_simd_splat<__builtin_m64x2>(true)
    var t4 = __builtin_simd_splat<__builtin_m32x4>(true)
    var t8 = __builtin_simd_splat<__builtin_m16x8>(true)
    var t16 = __builtin_simd_splat<__builtin_m8x16>(true)
    var t32 = __builtin_simd_splat<__builtin_m8x32>(true)
    var t64 = __builtin_simd_splat<__builtin_m8x64>(true)
    // CHECK: bitmask 3 15 255 65535 4294967295 18446744073709551615
    io::println(f"bitmask {__builtin_simd_bitmask(t2)} {__builtin_simd_bitmask(t4)} {__builtin_simd_bitmask(t8)} {__builtin_simd_bitmask(t16)} {__builtin_simd_bitmask(t32)} {__builtin_simd_bitmask(t64)}")
    t4[0] = false
    t64[63] = false
    var none8 = __builtin_simd_splat<__builtin_m64x8>(false)
    // CHECK: reduce false true false true false false 14 9223372036854775807
    io::println(f"reduce {__builtin_simd_all(t4)} {__builtin_simd_any(t4)} {__builtin_simd_all(t64)} {__builtin_simd_any(t64)} {__builtin_simd_any(none8)} {__builtin_simd_all(none8)} {__builtin_simd_bitmask(t4)} {__builtin_simd_bitmask(t64)}")
    var e: __builtin_i64x2 = [0, -9223372036854775807 - 1]
    var m = e as __builtin_m64x2
    var u = m as __builtin_u64x2
    var wide = t4 as __builtin_m64x4
    // CHECK: tomask false true 0 18446744073709551615 14
    io::println(f"tomask {m[0]} {m[1]} {u[0]} {u[1]} {__builtin_simd_bitmask(wide)}")
}

fn o(x: __builtin_m32x4) -> i32 {
    return 1
}

fn o(x: __builtin_i32x4) -> i32 {
    return 2
}

fn <T> size(x: T) -> usize {
    return __builtin_size_of<T>()
}

fn arr(const x: [f32; 4]) -> i32 {
    return 1
}

fn arr(x: __builtin_f32x4) -> i32 {
    return 2
}

// CHECK: overload 1 2 16 16 1
fn tick(log: *i64, k: i64) -> i64 {
    *log = *log * 10 + k
    return k
}

fn order() {
    var log: i64 = 0
    var v: __builtin_i64x2 = [tick(&log, 1), tick(&log, 2)]
    var w = __builtin_simd_splat<__builtin_i64x2>(tick(&log, 3))
    var m = __builtin_simd_splat<__builtin_m64x2>(tick(&log, 4) > 0)
    var s = __builtin_simd_select(
        __builtin_simd_splat<__builtin_m64x2>(tick(&log, 5) > 0),
        __builtin_simd_splat<__builtin_i64x2>(tick(&log, 6)),
        __builtin_simd_splat<__builtin_i64x2>(tick(&log, 7)),
    )
    var sum = __builtin_simd_splat<__builtin_i64x2>(tick(&log, 8)) + __builtin_simd_splat<__builtin_i64x2>(tick(&log, 9))
    // CHECK: order 123456789 6 17
    io::println(f"order {log} {s[0]} {sum[1]}")
}

fn contract(a: f64, b: f64, c: f64) {
    var va = __builtin_simd_splat<__builtin_f64x2>(a)
    var vb = __builtin_simd_splat<__builtin_f64x2>(b)
    var vc = __builtin_simd_splat<__builtin_f64x2>(c)
    var lane = va * vb - vc
    var scalar = a * b - c
    // CHECK: contract [[X:[^ ]+]] [[X]]
    io::println(f"contract {lane[0]} {scalar}")
}

fn main() -> i32 {
    wrap()
    floats(0.0, 0.0)
    shifts(63)
    shifts(64)
    shifts(65)
    shifts16()
    var z: f32 = 0.0
    var w: __builtin_f32x16 = [z / z, 1.0 / z, -1.0 / z, 128.0, 127.99, -128.0, -129.0, -0.5, -1.0, 255.0, 256.0, 0.0, 0.0, 0.0, 0.0, 0.0]
    var zd: f64 = 0.0
    var v: __builtin_f64x8 = [zd / zd, 9223372036854775808.0, 9223372036854774784.0, -9223372036854775808.0, -9223372036854777856.0, 18446744073709551616.0, 18446744073709549568.0, -1.0]
    saturate(w, v)
    rounding()
    masks()
    var i = __builtin_simd_splat<__builtin_i32x4>(1)
    var mk = i == i
    io::println(f"overload {o(mk)} {o(i)} {size(mk)} {size(i)} {arr([1.0, 2.0, 3.0, 4.0])}")
    order()
    contract(0.1, 10.0, 1.0)
    return 0
}

// REQUIRES: host-x86_64
