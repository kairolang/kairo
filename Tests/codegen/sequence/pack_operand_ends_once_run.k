// A type pack forwards its elements, so its parameter refers to the local an
// element was bound to ahead of a later one with an effect. That local keeps
// its destructor: what the call was given ends once, after the call. Buf's
// move is member-wise, Own's empties what it moves from.

import std::io::println

var ended: string = ""

class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        if self.n != 0 {
            ended += f" ~{self.n}"
        }
    }
}

class Own {
    pub var n: i32

    fn Own(self, n: i32) {
        self.n = n
    }

    @move fn Own(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n != 0 {
            ended += f" ~{self.n}"
        }
    }
}

/// Reads what it is given.
class Sum {
    pub var k: i32

    fn Sum(self, b: Buf, k: i32) {
        self.k = b.n + k
    }

    fn Sum(self, b: Own, k: i32) {
        self.k = b.n + k
    }
}

class Many {
    pub var count: i32

    fn <...A> Many(self, ...args: A) {
        self.count = 0
        for _ in args {
            self.count += 1
        }
    }
}

struct Bad {
    var c: i32
}

fn may(n: i32) panic(Bad) -> i32 {
    if n > 50 {
        panic Bad { c: n }
    }

    return n
}

fn <...A> count(...args: A) -> i32 {
    var n = 0
    for _ in args {
        n += 1
    }

    return n
}

fn <...A> hand_on(...args: A) -> i32 {
    var *p = @create Sum(args...)
    var r  = p->k
    @destroy p
    return r
}

fn emplace_buf(n: i32) panic(Bad) -> i32 {
    var v: [Sum]
    var b        = Buf(1)
    v.emplace(b, ({ b = Buf(0); may(n) }))
    return v[0].k
}

fn emplace_own(n: i32) panic(Bad) -> i32 {
    var v: [Sum]
    var b        = Own(1)
    v.emplace(b, ({ b = Own(2); may(n) }))
    return v[0].k
}

fn emplace_made(n: i32) panic(Bad) -> i32 {
    var v: [Sum]
    v.emplace(Buf(1), may(n))
    v.emplace(Own(2), may(n))
    return v[0].k + v[1].k
}

fn counted(n: i32) panic(Bad) -> i32 {
    var b = Buf(1)
    return count(b, ({ b = Buf(0); may(n) }), Own(3), may(n))
}

fn handed_on(n: i32) panic(Bad) -> i32 {
    return hand_on(Buf(1), may(n)) + hand_on(Own(2), may(n))
}

fn created(n: i32) panic(Bad) -> i32 {
    var b  = Buf(1)
    var *p = @create Many(b, ({ b = Buf(0); may(n) }), Own(3))
    var r  = p->count
    @destroy p
    return r
}

fn row(const name: string, got: i32) {
    println(f"{name}: {got}{ended}.")
    ended = ""
}

fn main() -> i32 {
    for n in [4, 60] {
        row("emplace buf", try emplace_buf(n) catch e: Bad => e.c)
        row("emplace own", try emplace_own(n) catch e: Bad => e.c)
        row("emplace made", try emplace_made(n) catch e: Bad => e.c)
        row("counted", try counted(n) catch e: Bad => e.c)
        row("handed on", try handed_on(n) catch e: Bad => e.c)
        row("created", try created(n) catch e: Bad => e.c)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: emplace buf: 5 ~1.
// CHECK-NEXT: emplace own: 5 ~1 ~2.
// CHECK-NEXT: emplace made: 11 ~1 ~2.
// CHECK-NEXT: counted: 4 ~3 ~1.
// CHECK-NEXT: handed on: 11 ~1 ~2.
// CHECK-NEXT: created: 3 ~3 ~1.
// CHECK-NEXT: emplace buf: 60 ~1.
// CHECK-NEXT: emplace own: 60 ~1 ~2.
// CHECK-NEXT: emplace made: 60 ~1.
// CHECK-NEXT: counted: 60 ~1.
// CHECK-NEXT: handed on: 60 ~1.
// CHECK-NEXT: created: 60 ~1.
