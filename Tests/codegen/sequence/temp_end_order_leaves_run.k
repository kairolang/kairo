// XFAIL: *
// A value in braces that leaves the expression, by a `return` in its block or
// by a panic, ends what the braces have built and the temporaries beside it
// last made first. Waits on storage for a finished field: it ends with the
// braces, ahead of a temporary held to the end of the statement

import std::io::println

class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
        println(f"make {n}")
    }

    @move fn Buf(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n > 0 {
            println(f"end {self.n}")
        }
    }
}

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

struct Rec {
    var a: Buf = Buf(0)
    var p: i32 = 0
    var k: i32 = 0
}

fn num(const b: Buf) -> i32 {
    return b.n
}

fn may(q: i32) panic(Bad) -> i32 {
    if q > 7 {
        panic Bad { }
    }

    return q
}

fn leaves(q: i32) -> i32 {
    println(
        f"read {(Rec { a: Buf(q), p: num(Buf(100 + q)), k: ({ if q > 7 { return 0 } q }) }).a.n}",
    )

    return 1
}

fn panics(q: i32) panic(Bad) -> i32 {
    println(f"read {(Rec { a: Buf(q), p: num(Buf(100 + q)), k: may(q) }).a.n}")
    return 1
}

fn main() -> i32 {
    println("return")
    leaves(9)
    println("panic")
    try {
        panics(9)
    } catch e: Bad {
        println("caught")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      return
// CHECK-NEXT: make 9
// CHECK-NEXT: make 109
// CHECK-NEXT: end 109
// CHECK-NEXT: end 9
// CHECK-NEXT: panic
// CHECK-NEXT: make 9
// CHECK-NEXT: make 109
// CHECK-NEXT: end 109
// CHECK-NEXT: end 9
// CHECK-NEXT: caught
