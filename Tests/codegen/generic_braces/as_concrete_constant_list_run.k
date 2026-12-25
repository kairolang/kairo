// An element of a list in braces of a generic body that is an operator on a choice
// between constants. It is worked out in the element type of the specialization's array,
// as in braces on the concrete type: 2147483647 + 1 is 2147483648 in an i64.

import std::io::println

struct AloneWholes { var k: [i64; 2] }
struct <T> Wholes { var v: T; var k: [i32; 2] }
struct <T> Wholes<*T> { var v: *T; var k: [i64; 2] }
struct AloneHalves { var k: [f64; 2] }
struct <T> Halves { var v: T; var k: [f32; 2] }
struct <T> Halves<*T> { var v: *T; var k: [f64; 2] }
struct AloneRows { var k: [[i64; 1]; 2] }
struct <T> Rows { var v: T; var k: [[i32; 1]; 2] }
struct <T> Rows<*T> { var v: *T; var k: [[i64; 1]; 2] }

fn sum_alone(b: bool) -> AloneWholes {
    return AloneWholes { k: [2147483647 + (if b => 1 else => 0), 1] }
}

fn <T> sum(t: T, b: bool) -> Wholes<T> {
    return Wholes<T> { v: t, k: [2147483647 + (if b => 1 else => 0), 1] }
}

fn fraction_alone(b: bool) -> AloneHalves {
    return AloneHalves { k: [1 + (if b => 0.2 else => 0.3), 1] }
}

fn <T> fraction(t: T, b: bool) -> Halves<T> {
    return Halves<T> { v: t, k: [1 + (if b => 0.2 else => 0.3), 1] }
}

fn row_alone(b: bool) -> AloneRows {
    return AloneRows { k: [[2147483647 + (if b => 1 else => 0)], [2]] }
}

fn <T> row(t: T, b: bool) -> Rows<T> {
    return Rows<T> { v: t, k: [[2147483647 + (if b => 1 else => 0)], [2]] }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"sum {sum_alone(true).k[0]} {sum(&y, true).k[0]}")
    println(f"sum {sum_alone(false).k[0]} {sum(&y, false).k[0]}")
    println(f"fraction {fraction_alone(true).k[0]} {fraction(&y, true).k[0]}")
    println(f"fraction {fraction_alone(false).k[0]} {fraction(&y, false).k[0]}")
    println(f"row {row_alone(true).k[0][0]} {row(&y, true).k[0][0]}")
    println(f"row {row_alone(false).k[0][0]} {row(&y, false).k[0][0]}")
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
// OUT:      sum 2147483648 2147483648
// OUT-NEXT: sum 2147483647 2147483647
// OUT-NEXT: fraction 1.2 1.2
// OUT-NEXT: fraction 1.3 1.3
// OUT-NEXT: row 2147483648 2147483648
// OUT-NEXT: row 2147483647 2147483647
