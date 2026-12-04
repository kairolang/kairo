// An integer literal at a float type is rounded once, to that type, with no
// warning, as a float literal with the same value is: 65519 at f16 is
// f16::MAX, 16777217 at f32 is 16777216.0. A literal wider than 128 bits
// takes a float too, f256 / f512 / f8 included. A literal that is exact at
// its type stays exact. The literal is typed before a minus applies, so
// `-0` at a float is -0.0. f80 / f128: int_literal_at_float_wide.k.

import std::io

fn main() -> i32 {
    var bad = 0

    var a: f16 = 65519
    var b: f16 = -65519
    if a != f16::MAX || b != f16::MIN {
        io::println("f16")
        bad += 1
    }

    var c: bf16 = 257
    if c != 256.0 {
        io::println("bf16")
        bad += 1
    }

    var d: f32 = 16777217
    var e      = 16777217f32
    if d != 16777216.0 || e != 16777216.0 {
        io::println("f32")
        bad += 1
    }

    var f: f64 = 9007199254740993
    var g: f64 = 18446744073709551617
    var h: f64 = 1606938044258990275541962092341162602522202993782792835301376
    if f != 9007199254740992.0 || g != 18446744073709551616.0 || h != 0x1p200 {
        io::println("f64")
        bad += 1
    }

    // 2^200 and 2^256 + 1 (a tie at f256's 237 bits, to even: 2^256); exact
    // at f512, so p - q is 1.
    var w: f256 = 1606938044258990275541962092341162602522202993782792835301376
    var x: f256 = 115792089237316195423570985008687907853269984665640564039457584007913129639937
    var p: f512 = 115792089237316195423570985008687907853269984665640564039457584007913129639937
    var q: f512 = 115792089237316195423570985008687907853269984665640564039457584007913129639936
    if (w as f64) != 0x1p200 || (x as f64) != 0x1p256 || ((p - q) as f64) != 1.0 {
        io::println("f256 / f512")
        bad += 1
    }

    // 17 is a tie at f8e4m3 (16 and 18), to even: 16.
    var r: f8e4m3 = 17
    var s: f8e5m2 = -3
    if (r as f32) != 16.0 || (s as f32) != -3.0 {
        io::println("f8")
        bad += 1
    }

    var k: f32 = 0
    var l: f64 = 12345
    if k != 0.0 || l != 12345.0 || k.is_sign_negative() {
        io::println("exact")
        bad += 1
    }

    var m: f64 = -0
    var n: f32 = -0
    if !m.is_sign_negative() || !n.is_sign_negative() || m != 0.0 {
        io::println("-0")
        bad += 1
    }

    io::println(f"bad {bad}")
    return bad
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// RUN: %t.exe | %FileCheck %s
// BUILD-NOT: warning
// CHECK: bad 0
