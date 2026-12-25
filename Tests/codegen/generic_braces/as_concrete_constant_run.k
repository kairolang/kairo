// An operator in braces of a generic body on a choice between constants. Each arm is
// worked out in the type of the specialization's field, as in braces on the concrete
// type: `1 + 9 / 2` is 5.5 in an f64, `4 << 29` is 2147483648 in an i64 and `~5` is -6
// where the first declaration has a u32.

import std::io::println

eval LARGE      = 2147483647
eval TENTH: f32 = 0.1

struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }
struct AloneWhole { var k: i64 }
struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct AloneHalf { var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct AloneSmall { var k: i32 }
struct <T> Small { var v: T; var k: i8 }
struct <T> Small<*T> { var v: *T; var k: i32 }
struct AloneQuad { var k: f128 }
struct <T> Quad { var v: T; var k: f64 }
struct <T> Quad<*T> { var v: *T; var k: f128 }
struct AloneFree { var k: i64 }
struct <T> Free { var v: T; var k: u32 }
struct <T> Free<*T> { var v: *T; var k: i64 }

fn quotient_alone(b: bool) -> AlonePart {
    return AlonePart { k: 1 + (if b => 9 / (3 - 1) else => 4) }
}

fn <T> quotient(t: T, b: bool) -> Part<T> {
    return Part<T> { v: t, k: 1 + (if b => 9 / (3 - 1) else => 4) }
}

fn right_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: 7 >> (if b => 1 else => 33) }
}

fn <T> right(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 7 >> (if b => 1 else => 33) }
}

fn left_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: (if b => 5 else => 4) << (if b => 2 else => 29) }
}

fn <T> left(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (if b => 5 else => 4) << (if b => 2 else => 29) }
}

fn named_alone(b: bool) -> AloneWhole {
    return AloneWhole { k: 1 + (if b => LARGE else => 3) }
}

fn <T> named(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + (if b => LARGE else => 3) }
}

fn product_alone(b: bool, c: bool) -> AloneWhole {
    return AloneWhole { k: (if b => 100000 else => 2) * (if c => 100000 else => 3) }
}

fn <T> product(t: T, b: bool, c: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (if b => 100000 else => 2) * (if c => 100000 else => 3) }
}

fn fraction_alone(b: bool) -> AloneHalf {
    return AloneHalf { k: 1.5 + (if b => TENTH else => 0.25) }
}

fn <T> fraction(t: T, b: bool) -> Half<T> {
    return Half<T> { v: t, k: 1.5 + (if b => TENTH else => 0.25) }
}

fn thirds_alone(b: bool) -> AloneHalf {
    return AloneHalf { k: (if b => 1 else => 3) / 3 }
}

fn <T> thirds(t: T, b: bool) -> Half<T> {
    return Half<T> { v: t, k: (if b => 1 else => 3) / 3 }
}

fn suffixed_alone(b: bool) -> AloneSmall {
    return AloneSmall { k: 1i8 + (if b => 127 else => 3) }
}

fn <T> suffixed(t: T, b: bool) -> Small<T> {
    return Small<T> { v: t, k: 1i8 + (if b => 127 else => 3) }
}

fn quad_alone(b: bool) -> AloneQuad {
    return AloneQuad { k: 1 + (if b => 0.2 else => 0.3) }
}

fn <T> quad(t: T, b: bool) -> Quad<T> {
    return Quad<T> { v: t, k: 1 + (if b => 0.2 else => 0.3) }
}

fn flipped_alone(b: bool) -> AloneFree {
    return AloneFree { k: ~(if b => 5 else => 3) }
}

fn <T> flipped(t: T, b: bool) -> Free<T> {
    return Free<T> { v: t, k: ~(if b => 5 else => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"quotient {quotient_alone(true).k} {quotient(&y, true).k}")
    println(f"quotient {quotient_alone(false).k} {quotient(&y, false).k}")
    println(f"right {right_alone(true).k} {right(&y, true).k}")
    println(f"right {right_alone(false).k} {right(&y, false).k}")
    println(f"left {left_alone(true).k} {left(&y, true).k}")
    println(f"left {left_alone(false).k} {left(&y, false).k}")
    println(f"named {named_alone(true).k} {named(&y, true).k}")
    println(f"named {named_alone(false).k} {named(&y, false).k}")
    println(
        f"product {product_alone(true, true).k} {product(&y, true, true).k}",
    )

    println(
        f"product {product_alone(true, false).k} {product(&y, true, false).k}",
    )

    println(f"fraction {fraction_alone(true).k} {fraction(&y, true).k}")
    println(f"fraction {fraction_alone(false).k} {fraction(&y, false).k}")
    println(f"thirds {thirds_alone(true).k} {thirds(&y, true).k}")
    println(f"thirds {thirds_alone(false).k} {thirds(&y, false).k}")
    println(f"suffixed {suffixed_alone(true).k} {suffixed(&y, true).k}")
    println(f"suffixed {suffixed_alone(false).k} {suffixed(&y, false).k}")
    println(f"quad {quad_alone(true).k} {quad(&y, true).k}")
    println(f"quad {quad_alone(false).k} {quad(&y, false).k}")
    println(f"flipped {flipped_alone(true).k} {flipped(&y, true).k}")
    println(f"flipped {flipped_alone(false).k} {flipped(&y, false).k}")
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
// OUT:      quotient 5.5 5.5
// OUT-NEXT: quotient 5 5
// OUT-NEXT: right 3 3
// OUT-NEXT: right 0 0
// OUT-NEXT: left 20 20
// OUT-NEXT: left 2147483648 2147483648
// OUT-NEXT: named 2147483648 2147483648
// OUT-NEXT: named 4 4
// OUT-NEXT: product 10000000000 10000000000
// OUT-NEXT: product 300000 300000
// OUT-NEXT: fraction 1.6000000014901161 1.6000000014901161
// OUT-NEXT: fraction 1.75 1.75
// OUT-NEXT: thirds 0.3333333333333333 0.3333333333333333
// OUT-NEXT: thirds 1 1
// OUT-NEXT: suffixed 128 128
// OUT-NEXT: suffixed 4 4
// OUT-NEXT: quad 1.2 1.2
// OUT-NEXT: quad 1.3 1.3
// OUT-NEXT: flipped -6 -6
// OUT-NEXT: flipped -4 -4
