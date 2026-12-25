// A value moved out of a local into braces, beside one that can hold a view or a
// value of another field, and a later value that gives the local a new value,
// leaves the function or panics. The field has the old value and the local the
// new one, and each ends once: where the function is left, the old one ends
// once the new one is in the local. A struct with a constructor, one without,
// and a generic record served by both. The end of an emptied value prints
// nothing.

import std::io::println

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        if self.n > 0 {
            println(f"drop {self.n}")
        }
    }

    @move fn Buf(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }
}

fn pick(a: *const i32, b: *const i32, i: i32) -> *const i32 {
    return if (i == 0) => a else => b
}

struct Built {
    var p: *const i32
    var m: Buf        = Buf(0)
    var k: i32        = 0
    fn Built(self, p: *const i32, z: i32) {
        self.p = p
    }
}

struct Plain { var m: Buf = Buf(0); var p: *const i32; var k: i32 = 0 }
struct <T> G { var p: *const i32; var m: Buf = Buf(0); var k: i32 = 0 }

struct <T> G<*T> {
    var p: *const i32
    var m: Buf        = Buf(0)
    var k: i32        = 0
    fn G(self, p: *const i32, z: i32) {
        self.p = p
    }
}

struct <> G<bool> { var m: Buf = Buf(0); var p: *const i32; var k: i32 = 0 }

fn built(q: i32) -> i32 {
    var a: i32 = 1
    var c: i32 = 2
    var i: i32 = 0
    var b      = Buf(q)
    var x = Built {
        p: pick(&a, &c, i),
        m: b,
        k: ({ b = Buf(71); println("refilled"); if q > 7 { return 0 } i = 1; 3 }),
    }

    println(f"own {x.m.n} {*x.p} {x.k} b {b.n}")
    return 1
}

fn plain(q: i32) -> i32 {
    var a: i32 = 1
    var c: i32 = 2
    var i: i32 = 0
    var b      = Buf(q)
    var x = Plain {
        p: pick(&a, &c, i),
        m: b,
        k: ({ b = Buf(71); println("refilled"); if q > 7 { return 0 } i = 1; 3 }),
    }

    println(f"own {x.m.n} {*x.p} {x.k} b {b.n}")
    return 1
}

fn <T> each(t: T, q: i32) -> i32 {
    var a: i32 = 1
    var c: i32 = 2
    var i: i32 = 0
    var b      = Buf(q)
    var x = G<T> {
        p: pick(&a, &c, i),
        m: b,
        k: ({ b = Buf(71); println("refilled"); if q > 7 { return 0 } i = 1; 3 }),
    }

    println(f"own {x.m.n} {*x.p} {x.k} b {b.n}")
    return 1
}

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

fn make(q: i32) panic(Bad) -> Buf {
    if q > 7 {
        panic Bad { }
    }

    return Buf(100 + q)
}

struct One {
    var a: Buf = Buf(0)
    var k: i32 = 0
    fn One(self, z: i32) { }
}

struct Two {
    var a: Buf = Buf(0)
    var c: Buf = Buf(0)
    fn Two(self, z: i32) { }
}

struct Three {
    var p: Buf = Buf(0)
    var a: Buf = Buf(0)
    var k: i32 = 0
    fn Three(self, z: i32) { }
}

fn refilled(q: i32) -> i32 {
    var b = Buf(q)
    var x = One { a: b, k: ({ b = Buf(q + 20); q }) }
    println(f"own {x.a.n} {x.k} b {b.n}")
    return 1
}

fn refilled_or_left(q: i32) -> i32 {
    var b = Buf(q)
    var x = One { a: b, k: ({ b = Buf(q + 20); if q > 7 { return 0 } q }) }
    println(f"own {x.a.n} {x.k} b {b.n}")
    return 1
}

fn panics(q: i32) panic(Bad) -> i32 {
    var b = Buf(q)
    var x = Two { a: b, c: make(q) }
    println(f"own {x.a.n} {x.c.n}")
    return 1
}

fn after_another(q: i32) -> i32 {
    var b = Buf(q)
    var x = Three { p: Buf(50), a: b, k: ({ if q > 7 { return 0 } q }) }
    println(f"own {x.p.n} {x.a.n} {x.k}")
    return 1
}

fn main() -> i32 {
    var y: i32 = 3
    println("built")
    built(5)
    built(9)
    println("plain")
    plain(5)
    plain(9)
    println("each")
    each(1, 5)
    each(1, 9)
    println("each")
    each(&y, 5)
    each(&y, 9)
    println("each")
    each(true, 5)
    each(true, 9)
    println("refilled")
    refilled(5)
    refilled(9)
    println("refilled or left")
    refilled_or_left(5)
    refilled_or_left(9)
    println("panics")
    println(f"gave {try panics(5) catch => 0}")
    println(f"gave {try panics(9) catch => 0}")
    println("after another")
    after_another(5)
    println("left")
    after_another(9)
    println("done")
    return 0
}

// OUT:      built
// OUT-NEXT: refilled
// OUT-NEXT: own 5 1 3 b 71
// OUT-NEXT: drop 5
// OUT-NEXT: drop 71
// OUT-NEXT: refilled
// OUT-NEXT: drop 9
// OUT-NEXT: drop 71
// OUT-NEXT: plain
// OUT-NEXT: refilled
// OUT-NEXT: own 5 1 3 b 71
// OUT-NEXT: drop 5
// OUT-NEXT: drop 71
// OUT-NEXT: refilled
// OUT-NEXT: drop 9
// OUT-NEXT: drop 71
// OUT-NEXT: each
// OUT-NEXT: refilled
// OUT-NEXT: own 5 1 3 b 71
// OUT-NEXT: drop 5
// OUT-NEXT: drop 71
// OUT-NEXT: refilled
// OUT-NEXT: drop 9
// OUT-NEXT: drop 71
// OUT-NEXT: each
// OUT-NEXT: refilled
// OUT-NEXT: own 5 1 3 b 71
// OUT-NEXT: drop 5
// OUT-NEXT: drop 71
// OUT-NEXT: refilled
// OUT-NEXT: drop 9
// OUT-NEXT: drop 71
// OUT-NEXT: each
// OUT-NEXT: refilled
// OUT-NEXT: own 5 1 3 b 71
// OUT-NEXT: drop 5
// OUT-NEXT: drop 71
// OUT-NEXT: refilled
// OUT-NEXT: drop 9
// OUT-NEXT: drop 71
// OUT-NEXT: refilled
// OUT-NEXT: own 5 5 b 25
// OUT-NEXT: drop 5
// OUT-NEXT: drop 25
// OUT-NEXT: own 9 9 b 29
// OUT-NEXT: drop 9
// OUT-NEXT: drop 29
// OUT-NEXT: refilled or left
// OUT-NEXT: own 5 5 b 25
// OUT-NEXT: drop 5
// OUT-NEXT: drop 25
// OUT-NEXT: drop 9
// OUT-NEXT: drop 29
// OUT-NEXT: panics
// OUT-NEXT: own 5 105
// OUT-NEXT: drop 105
// OUT-NEXT: drop 5
// OUT-NEXT: gave 1
// OUT-NEXT: drop 9
// OUT-NEXT: gave 0
// OUT-NEXT: after another
// OUT-NEXT: own 50 5 5
// OUT-NEXT: drop 5
// OUT-NEXT: drop 50
// OUT-NEXT: left
// OUT-NEXT: drop 50
// OUT-NEXT: drop 9
// OUT-NEXT: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
