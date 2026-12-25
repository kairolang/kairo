// A constant in braces of a generic body that is stored ahead of them, since the fields
// are in another order there. It is worked out in the type of the specialization's
// field, as in braces on the concrete type: 0.1 for an f64 field is 0.1, and `7 / 2` is
// 3.5.

import std::io::println

struct AloneHalf { var v: *i32; var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct AlonePart { var v: *i32; var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }
struct AloneQuad { var v: *i32; var k: f128 }
struct <T> Quad { var v: T; var k: f64 }
struct <T> Quad<*T> { var v: *T; var k: f128 }

fn half_alone(t: *i32, b: bool) -> AloneHalf {
    return AloneHalf { k: (if b => 0.1 else => 0.3), v: t }
}

fn <T> half(t: T, b: bool) -> Half<T> {
    return Half<T> { k: (if b => 0.1 else => 0.3), v: t }
}

fn part_alone(t: *i32, b: bool) -> AlonePart {
    return AlonePart { k: (if b => 7 / 2 else => 1), v: t }
}

fn <T> part(t: T, b: bool) -> Part<T> {
    return Part<T> { k: (if b => 7 / 2 else => 1), v: t }
}

fn quad_alone(t: *i32, b: bool) -> AloneQuad {
    return AloneQuad { k: (if b => 0.1 else => 0.3), v: t }
}

fn <T> quad(t: T, b: bool) -> Quad<T> {
    return Quad<T> { k: (if b => 0.1 else => 0.3), v: t }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"half {half_alone(&y, true).k} {half(&y, true).k}")
    println(f"half {half_alone(&y, false).k} {half(&y, false).k}")
    println(f"part {part_alone(&y, true).k} {part(&y, true).k}")
    println(f"part {part_alone(&y, false).k} {part(&y, false).k}")
    println(f"quad {quad_alone(&y, true).k} {quad(&y, true).k}")
    println(f"quad {quad_alone(&y, false).k} {quad(&y, false).k}")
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
// OUT:      half 0.1 0.1
// OUT-NEXT: half 0.3 0.3
// OUT-NEXT: part 3.5 3.5
// OUT-NEXT: part 1 1
// OUT-NEXT: quad 0.1 0.1
// OUT-NEXT: quad 0.3 0.3
