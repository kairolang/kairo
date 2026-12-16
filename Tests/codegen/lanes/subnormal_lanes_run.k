// RUN: rm -f %t.exe %t2.exe %t.arm %t2.arm
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t2.exe
// RUN: %t2.exe | %FileCheck %s
// RUN: %if run-armv7-linux-musl %{ %kairo %s -o %t.arm --target=armv7-linux-musleabihf && %t.arm | %FileCheck %s %}
// RUN: %if run-armv7-linux-musl %{ %kairo %s -O2 -o %t2.arm --target=armv7-linux-musleabihf && %t2.arm | %FileCheck %s %}
// REQUIRES: default-sysroot
//
// Float lane `+ - * /`, their compound forms, the six comparisons and the
// float reductions compute subnormals exactly on every target, the 32-bit
// ARM default (`neon`) included, whose Advanced SIMD unit flushes them to
// zero: there each lane runs on the scalar unit. The operands come through
// an exported function that is never inlined, so nothing is folded before
// the run-time form runs. Widths 4, 8 and 16 (one, two and four `q`
// registers on ARM).

import std::io

fn b32(x: f32) -> u32 {
    return __builtin_bitcast<u32, f32>(x)
}

fn f32of(b: u32) -> f32 {
    return __builtin_bitcast<f32, u32>(b)
}

fn f4(v: __builtin_f32x4) -> string {
    return f"{b32(v[0]):#x} {b32(v[1]):#x} {b32(v[2]):#x} {b32(v[3]):#x}"
}

fn m4(m: __builtin_m32x4) -> string {
    return f"{m[0]} {m[1]} {m[2]} {m[3]}"
}

@no_inline
pub fn ops(a:   __builtin_f32x4,
           b:   __builtin_f32x4,
           z:   __builtin_f32x4,
           one: __builtin_f32x4,
           p:   __builtin_f32x4) {
    // CHECK: add 0x2 0x3 0x800000 0x800000
    io::println(f"add {f4(a + b)}")
    // CHECK: sub 0x0 0x80000001 0x807ffffe 0x0
    io::println(f"sub {f4(b - a)}")
    // CHECK: mul 0x1 0x2 0x7fffff 0x400000
    io::println(f"mul {f4(a * one)}")
    // CHECK: div 0x1 0x2 0x7fffff 0x400000
    io::println(f"div {f4(a / one)}")
    var c = a
    c += b
    // CHECK: adda 0x2 0x3 0x800000 0x800000
    io::println(f"adda {f4(c)}")
    c -= b
    // CHECK: suba 0x1 0x2 0x7fffff 0x400000
    io::println(f"suba {f4(c)}")
    c *= one
    c /= one
    // CHECK: mula 0x1 0x2 0x7fffff 0x400000
    io::println(f"mula {f4(c)}")
    // CHECK: gt true true true true lt true true true true
    io::println(f"gt {m4(a > z)} lt {m4(z < a)}")
    // CHECK: ge true true true true le false false false false
    io::println(f"ge {m4(a >= z)} le {m4(a <= z)}")
    // CHECK: eq false false false false ne true true true true
    io::println(f"eq {m4(a == z)} ne {m4(a != z)}")
    // CHECK: radd 0xc00002 rmul 0x800000
    io::println(
        f"radd {b32(__builtin_simd_reduce_add(a)):#x} rmul {b32(__builtin_simd_reduce_mul(p)):#x}",
    )
}

@no_inline
pub fn widths(x: *__builtin_f32x16, y: *__builtin_f32x8) {
    var s = *x - (*x + *x)
    // CHECK: f32x16 0x80000001 0x80000002 0x80000001 0x807fffff
    io::println(
        f"f32x16 {b32(s[0]):#x} {b32(s[1]):#x} {b32(s[8]):#x} {b32(s[15]):#x}",
    )

    var t = *y + *y
    // CHECK: f32x8 0x2 0xfffffe 0x2 0xfffffe
    io::println(
        f"f32x8 {b32(t[0]):#x} {b32(t[3]):#x} {b32(t[4]):#x} {b32(t[7]):#x}",
    )
}

fn main() -> i32 {
    var a: __builtin_f32x4 = [f32of(1), f32of(2), f32of(0x7FFFFF), f32of(0x400000)]
    var b:   __builtin_f32x4 = [f32of(1), f32of(1), f32of(1), f32of(0x400000)]
    var z:   __builtin_f32x4 = [0.0, 0.0, 0.0, 0.0]
    var one: __builtin_f32x4 = [1.0, 1.0, 1.0, 1.0]
    var p:   __builtin_f32x4 = [f32of(0x400000), 2.0, 1.0, 1.0]
    ops(a, b, z, one, p)
    var e = f32of(1)
    var x: __builtin_f32x16 = [e, f32of(2), e, e, e, e, e, e, e, e, e, e, e, e, e, f32of(0x7FFFFF)]
    var y: __builtin_f32x8 = [
        f32of(1),        f32of(2), f32of(3), f32of(0x7FFFFF), f32of(1), f32of(2), f32of(3),
        f32of(0x7FFFFF),
    ]

    widths(&x, &y)
    return 0
}
