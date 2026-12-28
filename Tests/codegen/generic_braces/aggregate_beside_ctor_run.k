// Braces of a generic body at an instance whose class is an aggregate build
// every field in place, in order, also where a specialization of the record has
// a constructor: a value moved from a local is moved where it is written, beside
// another class value, ahead of one that assigns the local again, and beside a
// view of a temporary, whether a later value leaves the function or not.

import std::io::println

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
    }

    @move fn Buf(self, other: Self) = default
}

struct <T> Two { var a: Buf = Buf(0); var c: Buf = Buf(0) }
struct <T> Two<*T> {
    var a: Buf = Buf(0)
    var c: Buf = Buf(0)
    fn Two(self, z: i32) { }
}

struct <T> Three { var p: Buf = Buf(0); var a: Buf = Buf(0); var k: i32 = 0 }
struct <T> Three<*T> {
    var p: Buf = Buf(0)
    var a: Buf = Buf(0)
    var k: i32 = 0
    fn Three(self, z: i32) { }
}

struct <T> One { var a: Buf = Buf(0); var k: i32 = 0 }
struct <T> One<*T> {
    var a: Buf = Buf(0)
    var k: i32 = 0
    fn One(self, z: i32) { }
}

struct <T> Hold { var a: Buf = Buf(0); var p: *const i32?; var k: i32 = 0 }
struct <T> Hold<*T> {
    var a: Buf         = Buf(0)
    var p: *const i32?
    var k: i32         = 0
    fn Hold(self, z: i32) { }
}

fn make(q: i32) panic(Bad) -> Buf {
    if q > 7 {
        panic Bad { }
    }

    return Buf(100 + q)
}

fn view(const r: Buf) -> *const i32 {
    return const &r.n
}

fn <T> two(t: T, q: i32) panic(Bad) -> i32 {
    var b = Buf(q)
    var x = Two<T> { a: b, c: make(q) }
    println(f"own {x.a.n} {x.c.n}")
    return 1
}

fn <T> three(t: T, q: i32) -> i32 {
    var b = Buf(q)
    var x = Three<T> { p: Buf(50), a: b, k: ({ if q > 7 { return 0 } q }) }
    println(f"own {x.p.n} {x.a.n} {x.k}")
    return 1
}

fn <T> refill(t: T, q: i32) -> i32 {
    var b = Buf(q)
    var x = One<T> { a: b, k: ({ b = Buf(q + 20); if q > 7 { return 0 } q }) }
    println(f"own {x.a.n} {x.k} {b.n}")
    return 1
}

fn <T> refill_stays(t: T, q: i32) -> i32 {
    var b = Buf(q)
    var x = One<T> { a: b, k: ({ b = Buf(q + 20); q }) }
    println(f"own {x.a.n} {x.k} {b.n}")
    return 1
}

fn <T> viewed(t: T, q: i32) -> i32 {
    var b = Buf(q)
    println(
        f"hold {(Hold<T> { a: b, p: view(Buf(100 + q)), k: ({ if q > 7 { return 0 } q }) }).a.n}",
    )

    return 1
}

fn main() -> i32 {
    println("two")
    try two(1, 5) catch => 0
    println("two leaves")
    try two(1, 9) catch => 0
    println("three")
    three(1, 5)
    println("three leaves")
    three(1, 9)
    println("refill")
    refill(1, 5)
    println("refill leaves")
    refill(1, 9)
    println("refill stays")
    refill_stays(1, 5)
    println("viewed")
    viewed(1, 5)
    println("viewed leaves")
    viewed(1, 9)
    return 0
}

// OUT:      two
// OUT-NEXT: drop 105
// OUT-NEXT: own 5 105
// OUT-NEXT: drop 105
// OUT-NEXT: drop 5
// OUT-NEXT: two leaves
// OUT-NEXT: drop 9
// OUT-NEXT: three
// OUT-NEXT: own 50 5 5
// OUT-NEXT: drop 5
// OUT-NEXT: drop 50
// OUT-NEXT: three leaves
// OUT-NEXT: drop 9
// OUT-NEXT: drop 50
// OUT-NEXT: refill
// OUT-NEXT: drop 25
// OUT-NEXT: own 5 5 25
// OUT-NEXT: drop 5
// OUT-NEXT: drop 25
// OUT-NEXT: refill leaves
// OUT-NEXT: drop 29
// OUT-NEXT: drop 9
// OUT-NEXT: drop 29
// OUT-NEXT: refill stays
// OUT-NEXT: drop 25
// OUT-NEXT: own 5 5 25
// OUT-NEXT: drop 5
// OUT-NEXT: drop 25
// OUT-NEXT: viewed
// OUT-NEXT: hold 5
// OUT-NEXT: drop 5
// OUT-NEXT: drop 105
// OUT-NEXT: viewed leaves
// Each of the two ends once; which one is first is not asserted.
// OUT-NEXT: drop [[#ONE:]]
// OUT-NEXT: drop [[#118 - ONE]]
// OUT-NOT:  drop

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
