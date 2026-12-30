// The primary and its full specialization declare the same fields in the same
// order. The primary's are stored as declared, since one is sized by T, and the
// specialization's in an order of its own that wastes no space. Braces in a
// generic body match by name in both, and so do they at each concrete type.

import std::io::println

struct <T> F {
    var a: u8  = 0
    var b: u64 = 0
    var c: u8  = 0
    var p: T?  = null
    fn F(self, n: i32) {
        self.a = 9
    }
}

struct <> F<bool> {
    var a: u8   = 0
    var b: u64  = 0
    var c: u8   = 0
    var p: bool = false
    fn F(self, n: i32) {
        self.a = 9
    }
}

fn <T> build(p: T) -> F<T> {
    return F<T> { a: 1, b: 2, c: 3 }
}

fn main() -> i32 {
    var g = build(5)
    println(f"primary {g.a} {g.b} {g.c}")
    var h = build(true)
    println(f"full {h.a} {h.b} {h.c}")
    var i = F<i32> { a: 1, b: 2, c: 3 }
    println(f"concrete primary {i.a} {i.b} {i.c}")
    var j = F<bool> { a: 1, b: 2, c: 3 }
    println(f"concrete full {j.a} {j.b} {j.c}")
    return 0
}

// OUT: primary 1 2 3
// OUT-NEXT: full 1 2 3
// OUT-NEXT: concrete primary 1 2 3
// OUT-NEXT: concrete full 1 2 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
