// A constant in an arm of an `if` or a `match`, or at the end of a block, is
// worked out in the type of the field that takes it, whichever declaration of
// the record serves the instance, as in braces on a concrete type: a quotient
// has its fraction in a float field and none in an integer field, a fraction is
// rounded once, and a sum wraps in the field's own width. The same holds where
// every declaration is a plain struct with a default for each field.

import std::io::println

struct Whole {
    var a: f64 = 0.0
    var b: f64 = 0.0
    var c: f64 = 0.0
    var d: f64 = 0.0
    var e: f64 = 0.0
}

struct Half {
    var a: f32 = 0.0
    var b: f32 = 0.0
    var c: f32 = 0.0
    var d: f32 = 0.0
    var e: f32 = 0.0
}

struct Byte { var a: i8 = 0; var b: i8 = 0; var c: i8 = 0; var d: i8 = 0 }

struct <T> G {
    var v: T
    var a: i32
    var b: i32
    var c: i32
    var d: i32
    var e: i32
}

struct <T> G<*T> {
    var v: *T
    var a: f64
    var b: f64
    var c: f64
    var d: f64
    var e: f64
}

struct <> G<bool> {
    var v: bool
    var a: f32  = 0.0
    var b: f32  = 0.0
    var c: f32  = 0.0
    var d: f32  = 0.0
    var e: f32  = 0.0
}

struct <T> B { var v: T; var a: i32; var b: i32; var c: i32; var d: i32 }
struct <T> B<*T> { var v: *T; var a: i8; var b: i8; var c: i8; var d: i8 }

fn <T> arms(t: T, q: i32) -> G<T> {
    return G<T> {
        v: t,
        a: match q { case 9 => 2 * 3 default => 1 },
        b: if q == 9 => 60 * 60 else => 1,
        c: ({ 100 + 100 }),
        d: if q == 9 => -(2 * 3) else => 1,
        e: match q { case 9 => 100000 * 1001 default => 6 / 2 },
    }
}

fn <T> bytes(t: T, q: i32) -> B<T> {
    return B<T> {
        v: t,
        a: match q { case 9 => (100 + 100) / (100 + 100) default => 5 },
        b: 100 / (1 << 7),
        c: (100 + 100) / (100 + 100),
        d: match q { case 9 => (100 + 100) / 2 default => 1 },
    }
}

struct Count { var a: i32 = 0; var b: i32 = 0; var c: i64 = 0; var d: i32 = 0; var e: i32 = 0 }

struct <T> F {
    var v: T
    var a: f64
    var b: f64
    var c: f32
    var d: f64
    var e: f64
}

struct <T> F<*T> {
    var v: *T
    var a: i32
    var b: i32
    var c: i64
    var d: i32
    var e: i32
}

fn <T> counts(t: T, q: i32) -> F<T> {
    return F<T> {
        v: t,
        a: match q { case 9 => 1 default => 2 },
        b: if q == 9 => 3 else => 4,
        c: ({ 5 }),
        d: match q { case 9 => 2 * 3 default => 7 / 2 },
        e: if q == 9 => -(60 * 60) else => ({ 100 + 100 }),
    }
}

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

fn may(n: i32) panic(Bad) -> f32 {
    if n < 0 {
        panic Bad { }
    }

    return 1.5
}

struct Cut {
    var a: f64 = 0.0
    var b: f64 = 0.0
    var c: f64 = 0.0
    var d: f64 = 0.0
    var e: f32 = 0.0
    var f: f64 = 0.0
}

struct <T> R {
    var v: T
    var a: i32
    var b: i32
    var c: f32
    var d: f32
    var e: f64
    var f: f32
}

struct <T> R<*T> {
    var v: *T
    var a: f64
    var b: f64
    var c: f64
    var d: f64
    var e: f32
    var f: f64
}

fn <T> rests(t: T, q: i32) -> R<T> {
    return R<T> {
        v: t,
        a: match q { case 9 => 7 / 2 default => 1 },
        b: if q == 9 => 1 + 7 / 2 else => ({ 5 / 2 }),
        c: match q {
            case 9  => 0.1
            case 8  => -1.5
            default => 1.5 * 2.0
        },
        d: ({ var z = q; z += 1; println(f"z {z}"); 0.1 + 0.2 }),
        e: if q == 9 => 0.1 else => 16777217,
        f: try may(q - 5) catch => 0.5,
    }
}

struct Plain { var k: f64 = 0.0; var j: f64 = 0.0; var m: i32 = 0 }
struct <T> D { var k: f32 = 0.0; var j: i32 = 0; var m: i8 = 0 }
struct <T> D<*T> { var k: f64 = 0.0; var j: f64 = 0.0; var m: i32 = 0 }

fn <T> bare(t: T, q: i32) -> D<T> {
    return D<T> { k: 0.1, j: 7 / 2, m: 100 + 100 }
}

fn <T> bare_arms(t: T, q: i32) -> D<T> {
    return D<T> {
        k: match q { case 9 => 0.1 default => 0.5 },
        j: ({ 7 / 2 }),
        m: if q == 9 => 100 + 100 else => 1,
    }
}

struct Lean { var k: f32 = 0.0; var j: i32 = 0; var m: f32 = 0.0 }
struct <T> E { var k: f64 = 0.0; var j: f64 = 0.0; var m: f64 = 0.0 }
struct <T> E<*T> { var k: f32 = 0.0; var j: i32 = 0; var m: f32 = 0.0 }

fn <T> lean(t: T, q: i32) -> E<T> {
    return E<T> { k: 0.3 - 0.1, j: 6, m: match q { case 9 => 0.3 - 0.1 default => 16777217 } }
}

// the value that leaves runs ahead of the braces, so it is a number by then
struct <T> L { var v: T; var k: f32; var j: i32 }
struct <T> L<*T> { var v: *T; var k: f64; var j: i32 }

fn <T> leaves(t: T, q: i32) -> f64 {
    var x = L<T> { v: t, j: q, k: ({ if q > 7 { return 0.25 } 2.5 }) }
    return x.k as f64 + x.j as f64
}

fn <T> tried(t: T, q: i32) -> f64 {
    var x = L<T> { v: t, j: q, k: if q == 9 => 2.5 else => try may(q) catch => 0.5 }
    return x.k as f64
}

fn main() -> i32 {
    var y: i32 = 3
    var w      = Whole { a: 2 * 3, b: 60 * 60, c: 100 + 100, d: -(2 * 3), e: 100000 * 1001 }
    var h      = Half { a: 2 * 3, b: 60 * 60, c: 100 + 100, d: -(2 * 3), e: 100000 * 1001 }
    var i      = arms(1, 9)
    var p      = arms(&y, 9)
    var b      = arms(true, 9)
    println(f"{i.a} {i.b} {i.c} {i.d} {i.e}")
    println(f"{w.a == p.a} {w.b == p.b} {w.c == p.c} {w.d == p.d} {w.e == p.e}")
    println(f"{h.a == b.a} {h.b == b.b} {h.c == b.c} {h.d == b.d} {h.e == b.e}")
    println(
        f"{p.a == 6.0} {p.d == -6.0} {arms(&y, 1).e == 3.0} {arms(true, 1).a == 1.0}",
    )

    var c = Byte {
        a: (100 + 100) / (100 + 100),
        b: 100 / (1 << 7),
        c: (100 + 100) / (100 + 100),
        d: (100 + 100) / 2,
    }

    var g = bytes(&y, 9)
    println(f"{c.a as i32} {c.b as i32} {c.c as i32} {c.d as i32}")
    println(f"{g.a as i32} {g.b as i32} {g.c as i32} {g.d as i32}")

    var k = Count { a: 1, b: 3, c: 5, d: 7 / 2, e: 100 + 100 }
    var m = counts(&y, 9)
    var n = counts(&y, 1)
    println(f"{k.a} {k.b} {k.c} {k.d} {k.e}")
    println(f"{m.a} {m.b} {m.c} {m.d} {m.e} / {n.a} {n.b} {n.c} {n.d} {n.e}")
    println(f"{counts(1, 1).d == 3.5} {counts(1, 9).a == 1.0}")

    var s = Cut { a: 7 / 2, b: 1 + 7 / 2, c: 0.1, d: 0.1 + 0.2, e: 0.1, f: 1.5 }
    var r = rests(&y, 9)
    var u = rests(&y, 1)
    println(
        f"{r.a == s.a} {r.b == s.b} {r.c == s.c} {r.d == s.d} {r.e == s.e} {r.f == s.f}",
    )

    println(f"{r.a} {r.b} / {u.a} {u.b} {u.c} {u.f}")
    println(f"{rests(&y, 8).c} {rests(1, 9).a} {rests(1, 9).b}")

    var o = Plain { k: 0.1, j: 7 / 2, m: 100 + 100 }
    var z = bare(&y, 9)
    var x = bare_arms(&y, 9)
    println(f"{z.k == o.k} {z.j == o.j} {z.m == o.m}")
    println(f"{x.k == o.k} {x.j == o.j} {x.m == o.m}")
    println(f"{bare(1, 9).j} {bare(1, 9).m as i32} {bare_arms(1, 1).k == 0.5}")

    var l = Lean { k: 0.3 - 0.1, j: 6, m: 16777217 }
    var a = lean(&y, 9)
    println(f"{a.k == l.k} {a.j == l.j} {a.m == l.k} {lean(&y, 1).m == l.m}")
    println(
        f"{lean(1, 9).k == 0.3 - 0.1} {lean(1, 9).j == 6.0} {lean(1, 1).m == 16777217.0}",
    )

    println(f"{leaves(&y, 5)} {leaves(&y, 9)} {leaves(1, 5)}")
    println(f"{tried(&y, 9)} {tried(&y, 1)} {tried(&y, -1)} {tried(1, -1)}")
    return 0
}

// OUT:      6 3600 200 -6 100100000
// OUT-NEXT: true true true true true
// OUT-NEXT: true true true true true
// OUT-NEXT: true true true true
// OUT-NEXT: 1 0 1 -28
// OUT-NEXT: 1 0 1 -28
// OUT-NEXT: 1 3 5 3 200
// OUT-NEXT: 1 3 5 6 -3600 / 2 4 5 3 200
// OUT-NEXT: true true
// OUT-NEXT: z 10
// OUT-NEXT: z 2
// OUT-NEXT: true true true true true true
// OUT-NEXT: 3.5 4.5 / 1 2.5 3 0.5
// OUT-NEXT: z 9
// OUT-NEXT: z 10
// OUT-NEXT: z 10
// OUT-NEXT: -1.5 3 4
// OUT-NEXT: true true true
// OUT-NEXT: true true true
// OUT-NEXT: 3 -56 true
// OUT-NEXT: true true true true
// OUT-NEXT: true true true
// OUT-NEXT: 7.5 0.25 7.5
// OUT-NEXT: 2.5 1.5 0.5 0.5

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
