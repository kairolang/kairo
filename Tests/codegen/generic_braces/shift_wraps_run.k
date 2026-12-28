// A shift over untyped numbers in braces of a generic body is worked out in the
// type of the field that takes it, as at a concrete type: the bits past its
// width are dropped, and a right shift reads what the left one kept.

import std::io::println

struct Plain {
    var a: i8  = 0
    var b: i16 = 0
    var c: u8  = 0
    var d: i8  = 0
    var e: u64 = 0
    var f: i8  = 0
}

struct <T> S {
    var v: T
    var a: i32 = 0
    var b: i32 = 0
    var c: i32 = 0
    var d: i32 = 0
    var e: u64 = 0
    var f: i32 = 0
}

struct <T> S<*T> {
    var a: i8  = 0
    var b: i16 = 0
    var c: u8  = 0
    var d: i8  = 0
    var e: u64 = 0
    var f: i8  = 0
    var v: *T
}

fn <T> make(t: T, n: i32) -> S<T> {
    return S<T> {
        v: t,
        a: 1 << 7,
        b: 1 << 15,
        c: 3 << (3 + 4),
        d: 1 << 7 >> 7,
        e: 1 << 63,
        f: if (n > 1) => 1 << 7 else => -1 << 2,
    }
}

fn main() -> i32 {
    var y: i32 = 3
    var c = Plain { a: 1 << 7, b: 1 << 15, c: 3 << (3 + 4), d: 1 << 7 >> 7, e: 1 << 63, f: 1 << 7 }
    var p = make(&y, 2)
    var q = make(true, 2)
    println(
        f"{c.a as i32} {c.b as i32} {c.c as i32} {c.d as i32} {c.e} {c.f as i32}",
    )

    println(
        f"{p.a as i32} {p.b as i32} {p.c as i32} {p.d as i32} {p.e} {p.f as i32} {make(&y, 1).f as i32}",
    )

    println(f"{q.a} {q.b} {q.c} {q.d} {q.e} {q.f} {make(true, 1).f}")
    return 0
}

// OUT:      -128 -32768 128 -1 9223372036854775808 -128
// OUT-NEXT: -128 -32768 128 -1 9223372036854775808 -128 -4
// OUT-NEXT: 128 32768 384 1 9223372036854775808 128 -4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
