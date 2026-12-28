// A `match` of three arms or more is a value like any other in braces: each arm
// gives its field what the same braces give it on a concrete type, for constants,
// values known at run time, the cases of an enum and strings, and it can stand
// beside a field that can be neither copied nor moved. An arm of an `if` or a
// `match` can make an object, which the constructor of a specialization builds in
// its field. An object an arm makes for a call is a temporary: it ends after
// the values of the later fields, as on a concrete type. A string handed to a call
// goes there from a block too.

import std::io::println

enum Kind { One, Two, Many { n: i32 } }

fn name(n: i32) -> string {
    return f"n{n}"
}

fn say(n: i32) -> i32 {
    println(f"say {n}")
    return n
}

struct <T> R {
    var v: T
    var a: i32
    var c: f32
    var d: i32
    var e: i32
    var s: string
    var f: f32
}

struct <T> R<*T> {
    var v: *T
    var a: i32
    var c: f64
    var d: i64
    var e: i64
    var s: string
    var f: f64
}

fn <T> arms(t: T, q: i32, k: Kind) -> R<T> {
    return R<T> {
        v: t,
        a: say(q),
        c: match q {
            case 9  => 0.1
            case 8  => -1.5
            default => 7 / 2
        },
        d: match q {
            case 9  => say(1)
            case 8  => q
            default => 100 + 100
        },
        e: match k {
            case .One         => 5
            case .Two         => -(2 * 3)
            case .Many(var n) => match n {
                case 1  => 10
                case 2  => say(n) * 10
                default => n
            }
        },
        s: match q {
            case 9  => f"nine {q}"
            case 8  => "eight"
            default => name(q)
        },
        f: 0.5,
    }
}

class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"end {self.n}")
    }

    @move fn Buf(self, other: Self) = delete
}

struct <T> One { var a: Buf = Buf(0); var b: Buf = Buf(0); var k: i32 = 0 }
struct <T> One<*T> {
    var a: Buf = Buf(0)
    var b: Buf = Buf(0)
    var k: i32 = 0
    fn One(self, n: i32) { }
}

fn <T> objects(t: T, q: i32) -> i32 {
    var x = One<T> {
        a: match q { case 9 => Buf(5) default => Buf(1) },
        b: if q == 9 => Buf(6) else => Buf(2),
        k: q,
    }

    return x.a.n * 100 + x.b.n * 10 + x.k
}

class Pin {
    pub var n: i32

    fn Pin(self, n: i32) {
        self.n = n
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct Held { var v: *i32; var p: Pin = Pin(0); var c: i32 = 0 }

fn held(v: *i32, q: i32) -> i32 {
    var h = Held {
        v: v,
        p: Pin(say(4)),
        c: match q {
            case 9  => say(5)
            case 8  => 6
            default => 7
        },
    }

    return h.p.n * 10 + h.c
}

fn read(const b: Buf) -> i32 {
    println(f"read {b.n}")
    return b.n
}

struct <T> H { var p: Pin = Pin(0); var c: i32 = 0; var z: i32 = 0 }
struct <T> H<*T> {
    var p: Pin = Pin(0)
    var c: i32 = 0
    var z: i32 = 0
    fn H(self, n: i32) { }
}

fn <T> two(t: T, q: i32) -> i32 {
    var h = H<T> { p: Pin(4), c: read(match q { case 9 => Buf(5) default => Buf(1) }), z: say(3) }
    return h.p.n * 100 + h.c * 10 + h.z
}

fn <T> three(t: T, q: i32) -> i32 {
    var h = H<T> {
        p: Pin(4),
        c: read(
            match q {
                case 9  => Buf(6)
                case 8  => Buf(7)
                default => Buf(1)
            },
        ),
        z: say(3),
    }

    return h.p.n * 100 + h.c * 10 + h.z
}

struct Names {
    var p: Pin = Pin(0)
    var a: i32 = 0
    var b: i32 = 0
    var c: i32 = 0
    var d: i32 = 0
    fn Names(self, n: i32) { }
}

fn len(const s: string) -> i32 {
    return s.size() as i32
}

fn names(q: i32) {
    var h = Names {
        p: Pin(4),
        a: len(({ f"n{q}" })),
        b: len(({ name(q + 1) })),
        c: len(({ var s = name(q + 91) s })),
        d: len(f"name {q}"),
    }

    println(f"names {h.p.n} {h.a} {h.b} {h.c} {h.d}")
}

struct <T> L { var v: T; var f: i32; var k: i32 }
struct <T> L<*T> { var v: *T; var f: i64; var k: i64 }

fn <T> beside(t: T, q: i32) -> L<T> {
    return L<T> {
        v: t,
        f: read(Buf(q)),
        k: match q {
            case 9  => 5
            case 8  => 6
            default => 7
        },
    }
}

fn <T> within(t: T, q: i32) -> L<T> {
    return L<T> {
        v: t,
        f: q,
        k: match q {
            case 9  => read(Buf(5))
            case 8  => 6
            default => 7
        },
    }
}

fn main() -> i32 {
    var y: i32 = 3
    var a      = arms(&y, 9, Kind::One)
    var b      = arms(&y, 8, Kind::Two)
    var c      = arms(&y, 7, Kind::Many { n: 2 })
    println(f"{a.c} {a.d} {a.e} {a.s} {a.f} {*a.v}")
    println(f"{b.c} {b.d} {b.e} {b.s} {b.f}")
    println(f"{c.c} {c.d} {c.e} {c.s} {c.f}")
    var i = arms(1, 7, Kind::Many { n: 1 })
    var j = arms(1, 8, Kind::Many { n: 4 })
    println(f"{i.v} {i.c} {i.d} {i.e} {i.s} {i.f}")
    println(f"{j.v} {j.c} {j.d} {j.e} {j.s} {j.f}")
    println(f"{objects(&y, 9)}")
    println(f"{objects(1, 3)}")
    println(f"{held(&y, 9)} {held(&y, 8)} {held(&y, 1)}")
    println(f"{two(1, 9)}")
    println(f"{three(1, 9)}")
    names(9)
    var l = beside(&y, 9)
    var m = beside(1, 8)
    println(f"{l.f} {l.k} {*l.v} / {m.f} {m.k} {m.v}")
    var n = within(&y, 9)
    var o = within(1, 9)
    println(f"{n.f} {n.k} / {o.f} {o.k}")
    return 0
}

// OUT:      say 9
// OUT-NEXT: say 1
// OUT-NEXT: say 8
// OUT-NEXT: say 7
// OUT-NEXT: say 2
// OUT-NEXT: 0.1 1 5 nine 9 0.5 3
// OUT-NEXT: -1.5 8 -6 eight 0.5
// OUT-NEXT: 3.5 200 20 n7 0.5
// OUT-NEXT: say 7
// OUT-NEXT: say 8
// OUT-NEXT: 1 3.5 200 10 n7 0.5
// OUT-NEXT: 1 -1.5 8 4 eight 0.5
// OUT-NEXT: end 6
// OUT-NEXT: end 5
// OUT-NEXT: 569
// OUT-NEXT: end 2
// OUT-NEXT: end 1
// OUT-NEXT: 123
// OUT-NEXT: say 4
// OUT-NEXT: say 5
// OUT-NEXT: say 4
// OUT-NEXT: say 4
// OUT-NEXT: 45 46 47
// OUT-NEXT: read 5
// OUT-NEXT: say 3
// OUT-NEXT: end 5
// OUT-NEXT: 453
// OUT-NEXT: read 6
// OUT-NEXT: say 3
// OUT-NEXT: end 6
// OUT-NEXT: 463
// OUT-NEXT: names 4 2 3 4 6
// OUT-NEXT: read 9
// OUT-NEXT: end 9
// OUT-NEXT: read 8
// OUT-NEXT: end 8
// OUT-NEXT: 9 5 3 / 8 6 1
// OUT-NEXT: read 5
// OUT-NEXT: end 5
// OUT-NEXT: read 5
// OUT-NEXT: end 5
// OUT-NEXT: 9 5 / 9 5

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
