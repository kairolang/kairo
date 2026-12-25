// An operator on constants beside an arm known only at run time, in braces of a generic
// body. It is worked out in the type of the specialization's field, as in braces on the
// concrete type: `7 / 2` is 3.5 in an f64.

import std::io::println

struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }

fn beside_alone(n: i32, b: bool, c: bool) -> AlonePart {
    return AlonePart { k: if b => n else => 7 / (if c => 2 else => 3) }
}

fn <T> beside(t: T, n: i32, b: bool, c: bool) -> Part<T> {
    return Part<T> { v: t, k: if b => n else => 7 / (if c => 2 else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(
        f"beside {beside_alone(5, true, true).k} {beside(&y, 5, true, true).k}",
    )

    println(
        f"beside {beside_alone(5, false, true).k} {beside(&y, 5, false, true).k}",
    )

    println(
        f"beside {beside_alone(5, false, false).k} {beside(&y, 5, false, false).k}",
    )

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
// OUT:      beside 5 5
// OUT-NEXT: beside 3.5 3.5
// OUT-NEXT: beside 2.3333333333333335 2.3333333333333335
