// A choice between constants inside an operator with an operand known only at run time,
// in braces of a generic body. Each step is worked out in the type of the
// specialization's field, as in braces on the concrete type: 2000000000 + 2000000000 + 5
// is 4000000005 in an i64.

import std::io::println

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }

fn above_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: n + (2000000000 + (if b => 2000000000 else => 1)) }
}

fn <T> above(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: n + (2000000000 + (if b => 2000000000 else => 1)) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"above {above_alone(5, true).k} {above(&y, 5, true).k}")
    println(f"above {above_alone(5, false).k} {above(&y, 5, false).k}")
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
// OUT:      above 4000000005 4000000005
// OUT-NEXT: above 2000000006 2000000006
