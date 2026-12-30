// Numbers in braces of a generic body, for fields the specialization serving the
// instance gives another type: each value that a field of that type takes at a
// concrete type it takes here too, in an aggregate and through a constructor.
// A literal goes by its value, an arm of an `if` or `match` by its own, any
// other number by its type.

import std::io::println

struct <T> N {
    var a: i32      = 0
    var b: i64      = 0
    var c: f64      = 0.0
    var d: i32      = 0
    var e: i32      = 0
    var f: f64      = 0.0
    var g: [i32; 2] = [0, 0]
    var h: i32?     = null
    var i: i32      = 0
    var j: i32      = 0
    var k: i64      = 0
    var l: i64?     = null
}

struct <> N<bool> {
    var a: i8      = 0
    var b: i32     = 0
    var c: f32     = 0.0
    var d: i8      = 0
    var e: i16     = 0
    var f: f32     = 0.0
    var g: [i8; 2] = [0, 0]
    var h: i8?     = null
    var i: f32     = 0.0
    var j: u8      = 0
    var k: u64     = 0
    var l: i32?    = null
}

struct <T> N<*T> {
    var a: i8      = 0
    var b: i32     = 0
    var c: f32     = 0.0
    var d: i8      = 0
    var e: i16     = 0
    var f: f32     = 0.0
    var g: [i8; 2] = [0, 0]
    var h: i8?     = null
    var i: f32     = 0.0
    var j: u8      = 0
    var k: u64     = 0
    var l: i32?    = null
    fn N(self, n: i32) { }
}

fn <T> of(t: T, n: i32, s: i16, x: i8, u: u8) -> N<T> {
    return N<T> {
        a: -128,
        b: n,
        c: s,
        d: if n > 3 => 5 else => x,
        e: match n {
            case 4 => 300
            default => -8
        },
        f: 1.5,
        g: [6, x],
        h: 9,
        i: u,
        j: 25 * 10,
        k: 5000000000,
        l: n,
    }
}

fn by_name(n: i32, s: i16, x: i8, u: u8) -> N<bool> {
    return N<bool> {
        a: -128,
        b: n,
        c: s,
        d: if n > 3 => 5 else => x,
        e: match n {
            case 4 => 300
            default => -8
        },
        f: 1.5,
        g: [6, x],
        h: 9,
        i: u,
        j: 25 * 10,
        k: 5000000000,
        l: n,
    }
}

fn text(const p: N<bool>) -> string {
    return f"{p.a as i32} {p.b} {p.c} {p.d as i32} {p.e as i32} {p.f} {p.g[0] as i32} {p.g[1] as i32} {unwrap!(p.h) as i32} {p.i} {p.j as i32} {p.k} {unwrap!(p.l)}"
}

fn text(const p: N<*i32>) -> string {
    return f"{p.a as i32} {p.b} {p.c} {p.d as i32} {p.e as i32} {p.f} {p.g[0] as i32} {p.g[1] as i32} {unwrap!(p.h) as i32} {p.i} {p.j as i32} {p.k} {unwrap!(p.l)}"
}

fn main() -> i32 {
    var z: i32 = 0
    for var n: i32 = 3; n < 5; ++n {
        println(text(by_name(n, 7, 2, 200)))
        println(text(of(true, n, 7, 2, 200)))
        println(text(of(&z, n, 7, 2, 200)))
    }

    return 0
}

// OUT:      -128 3 7 2 -8 1.5 6 2 9 200 250 5000000000 3
// OUT-NEXT: -128 3 7 2 -8 1.5 6 2 9 200 250 5000000000 3
// OUT-NEXT: -128 3 7 2 -8 1.5 6 2 9 200 250 5000000000 3
// OUT-NEXT: -128 4 7 5 300 1.5 6 2 9 200 250 5000000000 4
// OUT-NEXT: -128 4 7 5 300 1.5 6 2 9 200 250 5000000000 4
// OUT-NEXT: -128 4 7 5 300 1.5 6 2 9 200 250 5000000000 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
