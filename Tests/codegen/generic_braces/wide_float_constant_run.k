// An f256 or f512 field of a specialization takes the untyped numbers of braces
// in a generic body that the first declaration's i32 or f64 takes. Each is worked
// out in the field's own type: 0.1 is that type's nearest, not the f64's. A row
// is the value from braces on a concrete type, then from the same braces in a
// generic body for the specialization, and whether the two are equal. The
// last rows have the f256 in the first declaration.

import std::io::println

struct Alone {
    var a: f256
    var b: f256
    var c: f256
    var d: f256
    var e: f256
    var f: f256
    var g: f256
    var h: f256
    var i: f256
    var j: f256
}

struct <T> G {
    var v: T
    var a: i32
    var b: i32
    var c: i32
    var d: i32
    var e: i32
    var f: f64
    var g: f64
    var h: f64
    var i: f64
    var j: f64
}

struct <T> G<*T> {
    var v: *T
    var a: f256
    var b: f256
    var c: f256
    var d: f256
    var e: f256
    var f: f256
    var g: f256
    var h: f256
    var i: f256
    var j: f256
}

fn f256_alone(c: bool) -> Alone {
    return Alone {
        a: 7,
        b: if c => 2 else => 3,
        c: 1 + 2,
        d: 1 + (if c => 2 else => 3),
        e: -5,
        f: 0.5,
        g: if c => 0.5 else => 0.25,
        h: 1 + (if c => 0.5 else => 0.25),
        i: 0.1,
        j: -0.5,
    }
}

fn <T> f256_braces(t: T, c: bool) -> G<T> {
    return G<T> {
        v: t,
        a: 7,
        b: if c => 2 else => 3,
        c: 1 + 2,
        d: 1 + (if c => 2 else => 3),
        e: -5,
        f: 0.5,
        g: if c => 0.5 else => 0.25,
        h: 1 + (if c => 0.5 else => 0.25),
        i: 0.1,
        j: -0.5,
    }
}

struct LongAlone {
    var a: f512
    var b: f512
    var c: f512
    var d: f512
    var e: f512
    var f: f512
    var g: f512
    var h: f512
    var i: f512
    var j: f512
}

struct <T> LongG {
    var v: T
    var a: i32
    var b: i32
    var c: i32
    var d: i32
    var e: i32
    var f: f64
    var g: f64
    var h: f64
    var i: f64
    var j: f64
}

struct <T> LongG<*T> {
    var v: *T
    var a: f512
    var b: f512
    var c: f512
    var d: f512
    var e: f512
    var f: f512
    var g: f512
    var h: f512
    var i: f512
    var j: f512
}

fn f512_alone(c: bool) -> LongAlone {
    return LongAlone {
        a: 7,
        b: if c => 2 else => 3,
        c: 1 + 2,
        d: 1 + (if c => 2 else => 3),
        e: -5,
        f: 0.5,
        g: if c => 0.5 else => 0.25,
        h: 1 + (if c => 0.5 else => 0.25),
        i: 0.1,
        j: -0.5,
    }
}

fn <T> f512_braces(t: T, c: bool) -> LongG<T> {
    return LongG<T> {
        v: t,
        a: 7,
        b: if c => 2 else => 3,
        c: 1 + 2,
        d: 1 + (if c => 2 else => 3),
        e: -5,
        f: 0.5,
        g: if c => 0.5 else => 0.25,
        h: 1 + (if c => 0.5 else => 0.25),
        i: 0.1,
        j: -0.5,
    }
}

struct BackAlone { var a: i32; var b: f64 }
struct <T> Back { var v: T; var a: f256; var b: f256 }
struct <T> Back<*T> { var v: *T; var a: i32; var b: f64 }

fn back_alone(c: bool) -> BackAlone {
    return BackAlone { a: 1 + (if c => 2 else => 3), b: 1 + (if c => 0.5 else => 0.25) }
}

fn <T> back_braces(t: T, c: bool) -> Back<T> {
    return Back<T> { v: t, a: 1 + (if c => 2 else => 3), b: 1 + (if c => 0.5 else => 0.25) }
}

fn main() -> i32 {
    var y: i32 = 3
    for c in [true, false] {
        var a = f256_alone(c)
        var g = f256_braces(&y, c)
        println(f"f256 a: {a.a} {g.a} {a.a == g.a}")
        println(f"f256 b: {a.b} {g.b} {a.b == g.b}")
        println(f"f256 c: {a.c} {g.c} {a.c == g.c}")
        println(f"f256 d: {a.d} {g.d} {a.d == g.d}")
        println(f"f256 e: {a.e} {g.e} {a.e == g.e}")
        println(f"f256 f: {a.f} {g.f} {a.f == g.f}")
        println(f"f256 g: {a.g} {g.g} {a.g == g.g}")
        println(f"f256 h: {a.h} {g.h} {a.h == g.h}")
        println(f"f256 i: {a.i} {g.i} {a.i == g.i}")
        println(f"f256 j: {a.j} {g.j} {a.j == g.j}")

        var p = f512_alone(c)
        var r = f512_braces(&y, c)
        println(f"f512 a: {p.a} {r.a} {p.a == r.a}")
        println(f"f512 b: {p.b} {r.b} {p.b == r.b}")
        println(f"f512 c: {p.c} {r.c} {p.c == r.c}")
        println(f"f512 d: {p.d} {r.d} {p.d == r.d}")
        println(f"f512 e: {p.e} {r.e} {p.e == r.e}")
        println(f"f512 f: {p.f} {r.f} {p.f == r.f}")
        println(f"f512 g: {p.g} {r.g} {p.g == r.g}")
        println(f"f512 h: {p.h} {r.h} {p.h == r.h}")
        println(f"f512 i: {p.i} {r.i} {p.i == r.i}")
        println(f"f512 j: {p.j} {r.j} {p.j == r.j}")

        var m = back_alone(c)
        var n = back_braces(&y, c)
        println(f"back a: {m.a} {n.a} {m.a == n.a}")
        println(f"back b: {m.b} {n.b} {m.b == n.b}")
    }

    return 0
}

// OUT:      f256 a: 7 7 true
// OUT-NEXT: f256 b: 2 2 true
// OUT-NEXT: f256 c: 3 3 true
// OUT-NEXT: f256 d: 3 3 true
// OUT-NEXT: f256 e: -5 -5 true
// OUT-NEXT: f256 f: 0.5 0.5 true
// OUT-NEXT: f256 g: 0.5 0.5 true
// OUT-NEXT: f256 h: 1.5 1.5 true
// OUT-NEXT: f256 i: 0.1 0.1 true
// OUT-NEXT: f256 j: -0.5 -0.5 true
// OUT-NEXT: f512 a: 7 7 true
// OUT-NEXT: f512 b: 2 2 true
// OUT-NEXT: f512 c: 3 3 true
// OUT-NEXT: f512 d: 3 3 true
// OUT-NEXT: f512 e: -5 -5 true
// OUT-NEXT: f512 f: 0.5 0.5 true
// OUT-NEXT: f512 g: 0.5 0.5 true
// OUT-NEXT: f512 h: 1.5 1.5 true
// OUT-NEXT: f512 i: 0.1 0.1 true
// OUT-NEXT: f512 j: -0.5 -0.5 true
// OUT-NEXT: back a: 3 3 true
// OUT-NEXT: back b: 1.5 1.5 true
// OUT-NEXT: f256 a: 7 7 true
// OUT-NEXT: f256 b: 3 3 true
// OUT-NEXT: f256 c: 3 3 true
// OUT-NEXT: f256 d: 4 4 true
// OUT-NEXT: f256 e: -5 -5 true
// OUT-NEXT: f256 f: 0.5 0.5 true
// OUT-NEXT: f256 g: 0.25 0.25 true
// OUT-NEXT: f256 h: 1.25 1.25 true
// OUT-NEXT: f256 i: 0.1 0.1 true
// OUT-NEXT: f256 j: -0.5 -0.5 true
// OUT-NEXT: f512 a: 7 7 true
// OUT-NEXT: f512 b: 3 3 true
// OUT-NEXT: f512 c: 3 3 true
// OUT-NEXT: f512 d: 4 4 true
// OUT-NEXT: f512 e: -5 -5 true
// OUT-NEXT: f512 f: 0.5 0.5 true
// OUT-NEXT: f512 g: 0.25 0.25 true
// OUT-NEXT: f512 h: 1.25 1.25 true
// OUT-NEXT: f512 i: 0.1 0.1 true
// OUT-NEXT: f512 j: -0.5 -0.5 true
// OUT-NEXT: back a: 4 4 true
// OUT-NEXT: back b: 1.25 1.25 true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
