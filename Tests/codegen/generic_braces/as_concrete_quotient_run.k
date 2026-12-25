// A quotient in braces of a generic body with an operand known only at run time, for a
// field that is an i32 in the first declaration and an f64 in the specialization. The
// f64 has the fraction, as in braces on the concrete type: 5 / 2 is 2.5.

import std::io::println

struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }

fn quotient_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: n / (if b => 2 else => 3) }
}

fn <T> quotient(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: n / (if b => 2 else => 3) }
}

fn under_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: (if b => 7 else => 9) / n }
}

fn <T> under(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: (if b => 7 else => 9) / n }
}

fn summed_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: (n + 2) / (if b => 2 else => 3) }
}

fn <T> summed(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: (n + 2) / (if b => 2 else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"quotient {quotient_alone(5, true).k} {quotient(&y, 5, true).k}")
    println(f"quotient {quotient_alone(5, false).k} {quotient(&y, 5, false).k}")
    println(f"under {under_alone(2, true).k} {under(&y, 2, true).k}")
    println(f"under {under_alone(2, false).k} {under(&y, 2, false).k}")
    println(f"summed {summed_alone(5, true).k} {summed(&y, 5, true).k}")
    println(f"summed {summed_alone(5, false).k} {summed(&y, 5, false).k}")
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
// OUT:      quotient 2.5 2.5
// OUT-NEXT: quotient 1.6666666666666667 1.6666666666666667
// OUT-NEXT: under 3.5 3.5
// OUT-NEXT: under 4.5 4.5
// OUT-NEXT: summed 3.5 3.5
// OUT-NEXT: summed 2.3333333333333335 2.3333333333333335
