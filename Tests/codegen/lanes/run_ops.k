// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// Lane vector and mask operations at run time, each lane against the
// scalar rule of its lane type: integer lanes wrap, a shift count
// is taken modulo the register width, float to integer `as`
// saturates, comparisons give masks whose lanes are 0 / -1, and the
// five core forms. Every operand comes through a function parameter,
// so nothing is folded before the backend's run-time form runs.

import std::io

fn i4(v: __builtin_i32x4) -> string {
    return f"{v[0]} {v[1]} {v[2]} {v[3]}"
}

fn f4(v: __builtin_f32x4) -> string {
    return f"{v[0]} {v[1]} {v[2]} {v[3]}"
}

fn m4(m: __builtin_m32x4) -> string {
    return f"{m[0]} {m[1]} {m[2]} {m[3]}"
}

fn ints(i: __builtin_i32x4, n: i64, c: __builtin_u32x4) {
    // CHECK: add 2 -4 6 -2
    io::println("add " + i4(i + i))
    // CHECK: neg -1 2 -3 -2147483647
    io::println("neg " + i4(-i))
    // CHECK: mul 1 4 9 1
    io::println("mul " + i4(i * i))
    // CHECK: shl31 -2147483648 0 -2147483648 -2147483648
    io::println("shl31 " + i4(i << 31))
    // A run-time count of 33 is 1 modulo 32.
    // CHECK: shr33 0 -1 1 1073741823
    io::println("shr33 " + i4(i >> n))
    // CHECK: shlv 1 -4 3 -256
    io::println("shlv " + i4(i << c))
    // CHECK: bits 2 -4 6 -2
    io::println("bits " + i4(((i & ~i) | ((i ^ ~i) & (i << 1))) ^ (i - i)))
}

fn small(b: __builtin_i8x16, u: __builtin_u8x16, n: i32) {
    // 8-bit lanes: counts 8 to 31 give 0 (sign fill for a signed `>>`),
    // 32 is 0 again.
    var r = b >> n
    var s = u >> n
    var l = b << n
    io::println(f"i8 n={n} sar={r[0]} shr={s[0]} shl={l[0]}")
}

fn floats(a: __builtin_f32x4, b: __builtin_f32x4) {
    // CHECK: fadd 3 1 3 1e+30
    io::println("fadd " + f4(a + b))
    // CHECK: fneg -1 0 -2.5 -1e+30
    io::println("fneg " + f4(-a))
    // CHECK: lt true true false false
    io::println("lt " + m4(a < b))
    // CHECK: tosat 2147483647 -2147483648 0 0
    var big: __builtin_f32x4 = [3e9, -3e9, 0.0 / 0.0, -0.5]
    io::println("tosat " + i4((big * b / b) as __builtin_i32x4))
    // CHECK: tou 3000000000 0 0 0
    var bu = (big * b / b) as __builtin_u32x4
    io::println(f"tou {bu[0]} {bu[1]} {bu[2]} {bu[3]}")
    // CHECK: nan-ne true
    var nan = big * b / b
    io::println(f"nan-ne {(nan != nan)[2]}")
}

fn masks(a: __builtin_f32x4, i: __builtin_i32x4) {
    var m  = a < __builtin_simd_splat<__builtin_f32x4>(2.0)
    var mi = m as __builtin_i32x4
    // CHECK: masks -1 -1 0 0
    io::println("masks " + i4(mi))
    // CHECK: any true all false bitmask 3
    io::println(f"any {__builtin_simd_any(m)} all {__builtin_simd_all(m)} bitmask {__builtin_simd_bitmask(m)}")
    // CHECK: tomask true false true true
    io::println("tomask " + m4(i as __builtin_m32x4))
    // CHECK: maskops false false true true
    io::println("maskops " + m4(((m ^ ~m) == ~(m | m)) | ((m != m) ^ (m & ~m))))
    var s = __builtin_simd_select(m, a, __builtin_simd_splat<__builtin_f32x4>(-0.0))
    // CHECK: select 1 -0 -0 -0
    io::println("select " + f4(s))
    var w = m as __builtin_m64x4
    // CHECK: widen true true false false
    io::println(f"widen {w[0]} {w[1]} {w[2]} {w[3]}")
    // CHECK: bitmask64 18446744073709551615
    io::println(f"bitmask64 {__builtin_simd_bitmask(__builtin_simd_splat<__builtin_m8x64>(true))}")
}

fn lanes(i: __builtin_i32x4, k: usize) {
    var v = i
    v[2] += 5
    v[3]++
    v[k] = 9
    var m = v == v
    m[1] = false
    m[2] &= false
    // CHECK: lanes 1 9 8 -2147483648 true false false true
    io::println(f"lanes {v[0]} {v[1]} {v[2]} {v[3]} {m[0]} {m[1]} {m[2]} {m[3]}")
    var z: __builtin_f64x2
    // CHECK: zero 0 0
    io::println(f"zero {z[0]} {z[1]}")
}

fn main() -> i32 {
    var i: __builtin_i32x4 = [1, -2, 3, 2147483647]
    var c: __builtin_u32x4 = [0, 1, 32, 40]
    ints(i, 33, c)
    var a: __builtin_f32x4 = [1.0, -0.0, 2.5, 1e30]
    var d: __builtin_f32x4 = [2.0, 1.0, 0.5, 1.0]
    floats(a, d)
    masks(a, [1, 0, -1, -2147483648])
    lanes(i, 1)
    var b = __builtin_simd_splat<__builtin_i8x16>(-128)
    var u = __builtin_simd_splat<__builtin_u8x16>(128)
    // CHECK: i8 n=7 sar=-1 shr=1 shl=0
    small(b, u, 7)
    // CHECK: i8 n=8 sar=-1 shr=0 shl=0
    small(b, u, 8)
    // CHECK: i8 n=32 sar=-128 shr=128 shl=-128
    small(b, u, 32)
    // CHECK: i8 n=33 sar=-64 shr=64 shl=0
    small(b, u, 33)
    // CHECK: i8 n=-1 sar=-1 shr=0 shl=0
    small(b, u, -1)
    return 0
}
