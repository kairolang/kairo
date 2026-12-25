// A shift of a literal by a count known only at run time, in braces of a generic body,
// for a field that is narrower in the specialization. The count is read modulo the
// width of that field, as in braces on the concrete type: `1 << 40` for an i32 field
// is 256.

import std::io::println

struct AloneLess { var k: i32 }
struct <T> Less { var v: T; var k: i64 }
struct <T> Less<*T> { var v: *T; var k: i32 }

fn shift_alone(n: i32) -> AloneLess {
    return AloneLess { k: 1 << n }
}

fn <T> shift(t: T, n: i32) -> Less<T> {
    return Less<T> { v: t, k: 1 << n }
}

fn picked_alone(n: i32, b: bool) -> AloneLess {
    return AloneLess { k: (if b => 1 else => 3) << n }
}

fn <T> picked(t: T, n: i32, b: bool) -> Less<T> {
    return Less<T> { v: t, k: (if b => 1 else => 3) << n }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"shift {shift_alone(5).k} {shift(&y, 5).k}")
    println(f"shift {shift_alone(33).k} {shift(&y, 33).k}")
    println(f"shift {shift_alone(40).k} {shift(&y, 40).k}")
    println(f"picked {picked_alone(40, true).k} {picked(&y, 40, true).k}")
    println(f"picked {picked_alone(40, false).k} {picked(&y, 40, false).k}")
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
// OUT-NEXT: shift 2 2
// OUT-NEXT: shift 256 256
// OUT-NEXT: picked 256 256
// OUT-NEXT: picked 768 768
