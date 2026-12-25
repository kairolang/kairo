// A shift of a literal by a count known only at run time, in braces of a generic body.
// The wider field of the specialization has the bits of its own type, as in braces on
// the concrete type: `1 << 40` for an i64 field is 1099511627776.

import std::io::println

struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct AloneLarge { var k: i128 }
struct <T> Large { var v: T; var k: i64 }
struct <T> Large<*T> { var v: *T; var k: i128 }

fn shift_alone(n: i32) -> AloneWhole {
    return AloneWhole { k: 1 << n }
}

fn <T> shift(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1 << n }
}

fn picked_alone(n: i32, b: bool) -> AloneWhole {
    return AloneWhole { k: (if b => 1 else => 3) << n }
}

fn <T> picked(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (if b => 1 else => 3) << n }
}

fn large_alone(n: i32) -> AloneLarge {
    return AloneLarge { k: 1 << n }
}

fn <T> large(t: T, n: i32) -> Large<T> {
    return Large<T> { v: t, k: 1 << n }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"shift {shift_alone(5).k} {shift(&y, 5).k}")
    println(f"shift {shift_alone(40).k} {shift(&y, 40).k}")
    println(f"picked {picked_alone(40, true).k} {picked(&y, 40, true).k}")
    println(f"picked {picked_alone(40, false).k} {picked(&y, 40, false).k}")
    println(f"large {large_alone(70).k} {large(&y, 70).k}")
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
// OUT:      shift 32 32
// OUT-NEXT: shift 1099511627776 1099511627776
// OUT-NEXT: picked 1099511627776 1099511627776
// OUT-NEXT: picked 3298534883328 3298534883328
// OUT-NEXT: large 1180591620717411303424 1180591620717411303424
