// A value for an array field sized by a value parameter, in braces of a generic
// body: every instance an aggregate serves takes it, whatever another
// specialization of the record is built by.

import std::io::println

struct <T, eval N: usize> Kept { var k: i32 = 0; var xs: [i32; N] }
struct <T, eval N: usize> Kept<*T, N> { var p: *T; var k: i32 = 0; var xs: [i32; N] }

fn <T> kept(t: T, q: i32) {
    var x = Kept<T, 2> { k: q, xs: [q, 3] }
    println(f"kept {x.k} {x.xs[0]} {x.xs[1]}")
}

struct <T, eval N: usize> Made { var k: i32 = 0; var xs: [i32; N] }
struct <T, eval N: usize> Made<*T, N> {
    var k:  i32      = 0
    var xs: [i32; N]
    fn Made(self, n: i32) { }
}

fn <T> made(t: T, q: i32) {
    var x = Made<T, 3> { k: q + 1, xs: [1, q, 3] }
    println(f"made {x.k} {x.xs[1]} {x.xs[2]}")
}

fn main() -> i32 {
    kept(1, 5)
    made(true, 6)
    return 0
}

// OUT:      kept 5 5 3
// OUT-NEXT: made 7 6 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
