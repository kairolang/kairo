// Literals at a float type that fit it keep their value: the largest finite
// value of each format, written as an integer, a decimal float and a hex
// float, and values just above it that round down to it. Underflow is 0. A
// literal rounds once, from its digits to its type.
// The f8 formats keep their defined overflow: an E4M3 literal too large
// saturates to its largest value, an E5M2 one is an infinity.

import std::io

fn main() -> i32 {
    var bad = 0

    var a: f16 = 65504
    var b: f16 = 65519
    var c: f16 = 65519.99
    var d: f16 = 0x1.ffcp15
    var e: f16 = -65_504
    if a != f16::MAX || b != f16::MAX || c != f16::MAX || d != f16::MAX || e != f16::MIN {
        io::println("f16 edge")
        bad += 1
    }

    var f: f32 = 340282346638528859811704183484516925440
    var g: f32 = 3.4028235e38
    if f != f32::MAX || g != f32::MAX {
        io::println("f32 edge")
        bad += 1
    }

    var h: f64 = 1.7976931348623157e308
    if h != f64::MAX {
        io::println("f64 edge")
        bad += 1
    }

    var fa: f80  = 1e4000
    var fb: f128 = 1e4000
    var fc       = 1e4000f80
    var fd: f80  = 1.18973149535723176502e4932
    var fe: f128 = 1.18973149535723176508575932662800702e4932
    if fa == f80::INFINITY || fa != fc || fb == f128::INFINITY || fd != f80::MAX || fe != f128::MAX {
        io::println("f80 / f128 edge")
        bad += 1
    }

    // bf16 rounds once from the digits: just under the midpoint of bf16's
    // MAX and 2^128 is MAX, and just over the tie of 1 and 1 + 2^-7 is
    // 1 + 2^-7 (through f32 both would land on the tie and round to even).
    var ba: bf16 = 3.396177529e38
    var bb: bf16 = 1.0039063
    if ba != bf16::MAX || bb != 1.0078125 {
        io::println("bf16 rounding")
        bad += 1
    }

    var i: f16 = 1e-10
    if i != 0.0 {
        io::println("f16 underflow")
        bad += 1
    }

    var j: f8e4m3 = 1000
    var k: f8e4m3 = 1000.0
    var l: f8e5m2 = 100000
    if j != f8e4m3::MAX || k != f8e4m3::MAX || l != f8e5m2::INFINITY {
        io::println("f8 overflow")
        bad += 1
    }

    io::println(f"bad {bad}")
    return bad
}

// --- lit wiring ---
// REQUIRES: host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: bad 0
