// A specialization that gives a field the type the primary gives it takes the
// same values: an array through a nullable, a slice of a local array, a
// pointer to const. One that gives it another type takes a value that
// converts to it as the braces of a concrete type do: a literal that fits, a
// list literal element by element, a wider integer.

import std::io::println

struct <T> F {
    var n: [u8; 2]?     = null
    var s: [const i32;]
    var p: *const i32
    var b: i32          = 0
    fn F(self, q: *const i32) {
        self.p = q
    }
}

struct <T> F<*T> {
    var b: i32          = 0
    var s: [const i32;]
    var n: [u8; 2]?     = null
    var p: *const i32
    fn F(self, q: *const i32) {
        self.p = q
    }
}

struct <T> W {
    var a: i32      = 0
    var l: i64      = 0
    var r: [i32; 2] = [0, 0]
    fn W(self, n: i32) { }
}

struct <T> W<*T> {
    var r: [i64; 2] = [0, 0]
    var a: i64      = 0
    var l: i32      = 0
    fn W(self, n: i32) { }
}

fn <T> same(t: T, q: *i32) -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var f           = F<T> { n: [1, 2], s: a, p: q, b: 3 }
    return f.s[0] + f.s[2] + *f.p + f.b + (if (f.n == null) => 100 else => 0)
}

fn <T> wide(t: T, n: i32) -> W<T> {
    return W<T> { a: n, l: 7, r: [8, 9] }
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"same {same(1, &x)} {same(&x, &x)}")
    var g = wide(1, 6)
    println(f"primary {g.a} {g.l} {g.r[0]} {g.r[1]}")
    var h = wide(&x, 6)
    println(f"partial {h.a} {h.l} {h.r[0]} {h.r[1]}")
    return 0
}

// OUT: same 12 12
// OUT-NEXT: primary 6 7 8 9
// OUT-NEXT: partial 6 7 8 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
