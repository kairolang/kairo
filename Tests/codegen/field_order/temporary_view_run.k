// A value in braces that points into a temporary may use it to the end of the
// statement, wherever the record stores the field and whatever runs beside it.

import std::io::println

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
        self.n = -1
    }

    @move fn Buf(self, other: Self) = default

    fn view(const self) -> *const i32 {
        return &self.n
    }
}

struct View { var p: *const i32; var b: i32 = 0 }

struct Two {
    var p: *const i32
    var q: *const i32
    var b: i32        = 0
}

struct Built {
    var p: *const i32
    var b: i32        = 0

    fn Built(self, p: *const i32) {
        self.p = p
    }
}

fn step(n: i32) -> i32 {
    println(f"step {n}")
    return n
}

fn made(at: *i32, n: i32) -> Buf {
    *at = 9
    return Buf(n)
}

fn show(const f: View) {
    println(f"use {*f.p} {f.b}")
}

fn show_two(const f: Two) {
    println(f"use {*f.p} {*f.q} {f.b}")
}

fn show_built(const f: Built) {
    println(f"use {*f.p} {f.b}")
}

fn main() -> i32 {
    show(View { p: Buf(7).view(), b: 3 })
    println("after")
    show(View { b: 4, p: Buf(8).view() })
    println("after")
    show(View { b: step(5), p: Buf(step(9)).view() })
    println("after")
    show_two(
        Two { b: step(6), q: Buf(step(10)).view(), p: Buf(step(11)).view() },
    )

    println("after")
    var i = 4
    show_built(Built { b: i, p: made(&i, 12).view() })
    println(f"after {i}")
    return 0
}

// OUT:      use 7 3
// OUT-NEXT: drop 7
// OUT-NEXT: after
// OUT-NEXT: use 8 4
// OUT-NEXT: drop 8
// OUT-NEXT: after
// OUT-NEXT: step 5
// OUT-NEXT: step 9
// OUT-NEXT: use 9 5
// OUT-NEXT: drop 9
// OUT-NEXT: after
// OUT-NEXT: step 6
// OUT-NEXT: step 10
// OUT-NEXT: step 11
// OUT-NEXT: use 11 10 6
// OUT-NEXT: drop 11
// OUT-NEXT: drop 10
// OUT-NEXT: after
// OUT-NEXT: use 12 4
// OUT-NEXT: drop 12
// OUT-NEXT: after 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
