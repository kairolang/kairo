// A negated literal written in hex, octal or binary keeps its value: C++ reads
// `0xF0000000` as an `unsigned`, whose negation wraps to a positive number.

import std::io

eval K: i64 = -0x80000000

fn id(x: i64) -> i64 {
    return x
}

fn main() -> i32 {
    var a: i64  = -0xF0000000
    var b: i64  = -0b11110000000000000000000000000000
    var c: i64  = -0o36000000000
    var d: i32  = -0x80000000
    var e: i128 = -0xFFFFFFFF
    var f: i64  = -(0xF000_0000)
    var g: i64  = -0x7FFFFFFF
    std::println(f"{a} {b} {c}")
    std::println(f"{d} {e} {f} {g}")
    std::println(f"{K} {id(-0xF0000000)} {-0xF0000000 < 0}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      -4026531840 -4026531840 -4026531840
// CHECK-NEXT: -2147483648 -4294967295 -4026531840 -2147483647
// CHECK-NEXT: -2147483648 -4026531840 true
