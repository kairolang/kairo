// A constant that a block with a statement gives in braces of a generic body, stored
// ahead of them since the block can leave the function. It is worked out in the type of
// the specialization's field, as in braces on the concrete type: 0.1 for an f64 field
// is 0.1.

import std::io::println

struct AloneLate { var v: *i32; var k: f64; var j: i32 }
struct <T> Late { var v: T; var k: f32; var j: i32 }
struct <T> Late<*T> { var v: *T; var k: f64; var j: i32 }

fn left_alone(t: *i32, q: i32) -> AloneLate {
    return AloneLate {
        v: t,
        j: q,
        k: ({ if q > 7 { return AloneLate { v: t, j: q, k: 0.25 } } 0.1 }),
    }
}

fn <T> left(t: T, q: i32) -> Late<T> {
    return Late<T> { v: t, j: q, k: ({ if q > 7 { return Late<T> { v: t, j: q, k: 0.25 } } 0.1 }) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"left {left_alone(&y, 1).k} {left(&y, 1).k}")
    println(f"left {left_alone(&y, 9).k} {left(&y, 9).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on braces of a generic body that work a number out in the type the field has
// in the instance, and not in the type of the first declaration's field.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      left 0.1 0.1
// OUT-NEXT: left 0.25 0.25
