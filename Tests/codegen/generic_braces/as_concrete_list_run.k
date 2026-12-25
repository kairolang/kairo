// An element of a list in braces of a generic body that is an operator on a number known
// only at run time. It is worked out in the element type of the specialization's array,
// as in braces on the concrete type: 2147483647 + 2 is 2147483649, 5 / 2 is 2.5.

import std::io::println

struct AloneWholes { var k: [i64; 2] }
struct <T> Wholes { var v: T; var k: [i32; 2] }
struct <T> Wholes<*T> { var v: *T; var k: [i64; 2] }
struct AloneParts { var k: [f64; 2] }
struct <T> Parts { var v: T; var k: [i32; 2] }
struct <T> Parts<*T> { var v: *T; var k: [f64; 2] }
struct AloneHalves { var k: [f64; 2] }
struct <T> Halves { var v: T; var k: [f32; 2] }
struct <T> Halves<*T> { var v: *T; var k: [f64; 2] }

fn sum_alone(n: i32, b: bool) -> AloneWholes {
    return AloneWholes { k: [n + (if b => 2 else => 3), 1] }
}

fn <T> sum(t: T, n: i32, b: bool) -> Wholes<T> {
    return Wholes<T> { v: t, k: [n + (if b => 2 else => 3), 1] }
}

fn quotient_alone(n: i32, b: bool) -> AloneParts {
    return AloneParts { k: [n / (if b => 2 else => 3), 1] }
}

fn <T> quotient(t: T, n: i32, b: bool) -> Parts<T> {
    return Parts<T> { v: t, k: [n / (if b => 2 else => 3), 1] }
}

fn fraction_alone(r: f32, b: bool) -> AloneHalves {
    return AloneHalves { k: [r + (if b => 0.25 else => 0.5), 0.5] }
}

fn <T> fraction(t: T, r: f32, b: bool) -> Halves<T> {
    return Halves<T> { v: t, k: [r + (if b => 0.25 else => 0.5), 0.5] }
}

fn main() -> i32 {
    var y: i32 = 3
    println(
        f"sum {sum_alone(2147483647, true).k[0]} {sum(&y, 2147483647, true).k[0]}",
    )

    println(
        f"sum {sum_alone(2147483647, false).k[0]} {sum(&y, 2147483647, false).k[0]}",
    )

    println(
        f"quotient {quotient_alone(5, true).k[0]} {quotient(&y, 5, true).k[0]}",
    )

    println(
        f"quotient {quotient_alone(5, false).k[0]} {quotient(&y, 5, false).k[0]}",
    )

    println(
        f"fraction {fraction_alone(0.1, true).k[0]} {fraction(&y, 0.1, true).k[0]}",
    )

    println(
        f"fraction {fraction_alone(0.1, false).k[0]} {fraction(&y, 0.1, false).k[0]}",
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
// OUT:      sum 2147483649 2147483649
// OUT-NEXT: sum 2147483650 2147483650
// OUT-NEXT: quotient 2.5 2.5
// OUT-NEXT: quotient 1.6666666666666667 1.6666666666666667
// OUT-NEXT: fraction 0.3500000014901161 0.3500000014901161
// OUT-NEXT: fraction 0.6000000014901161 0.6000000014901161
