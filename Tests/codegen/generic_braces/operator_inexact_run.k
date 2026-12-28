// An operator in braces of a generic body that is no whole number, or no number
// without rounding, in the type of the first declaration's field: a quotient with a
// rest, a fraction, `~` of an unsigned number, alone and as an element of a list. The
// number is the one of the specialization's field, as in braces on the concrete type.
// A row is the value from those, then from the braces in the generic body.

import std::io::println

struct AlonePart { var k: f64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }
struct AloneFree { var k: i64 }
struct <T> Free { var v: T; var k: u32 }
struct <T> Free<*T> { var v: *T; var k: i64 }
struct AloneHalf { var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct AloneHalves { var k: [f64; 2] }
struct <T> Halves { var v: T; var k: [f32; 2] }
struct <T> Halves<*T> { var v: *T; var k: [f64; 2] }
struct AloneFrees { var k: [i64; 2] }
struct <T> Frees { var v: T; var k: [u32; 2] }
struct <T> Frees<*T> { var v: *T; var k: [i64; 2] }
struct AloneList { var k: [f64; 2] }
struct <T> List { var v: T; var k: [i32; 2] }
struct <T> List<*T> { var v: *T; var k: [f64; 2] }

fn quotient_alone(n: i32, b: bool) -> AlonePart {
    return AlonePart { k: n / (if b => 2 else => 3) }
}

fn <T> quotient(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { v: t, k: n / (if b => 2 else => 3) }
}

fn flipped_alone(n: u32, b: bool) -> AloneFree {
    return AloneFree { k: ~(if b => n else => 3) }
}

fn <T> flipped(t: T, n: u32, b: bool) -> Free<T> {
    return Free<T> { v: t, k: ~(if b => n else => 3) }
}

fn fraction_alone(r: f32, b: bool) -> AloneHalf {
    return AloneHalf { k: r + (if b => 0.25 else => 0.5) }
}

fn <T> fraction(t: T, r: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: r + (if b => 0.25 else => 0.5) }
}

fn beside_alone(r: f32, b: bool) -> AloneHalf {
    return AloneHalf { k: 1.0 + (if b => r else => 2.0) }
}

fn <T> beside(t: T, r: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: 1.0 + (if b => r else => 2.0) }
}

fn tenths_alone(r: f32, b: bool) -> AloneHalf {
    return AloneHalf { k: -(r * (if b => 0.2 else => 0.3)) }
}

fn <T> tenths(t: T, r: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: -(r * (if b => 0.2 else => 0.3)) }
}

fn halves_alone(r: f32, b: bool) -> AloneHalves {
    return AloneHalves { k: [r + (if b => 0.25 else => 0.5), 0.5] }
}

fn <T> halves(t: T, r: f32, b: bool) -> Halves<T> {
    return Halves<T> { v: t, k: [r + (if b => 0.25 else => 0.5), 0.5] }
}

fn frees_alone(n: u32, b: bool) -> AloneFrees {
    return AloneFrees { k: [~(if b => n else => 3), 1] }
}

fn <T> frees(t: T, n: u32, b: bool) -> Frees<T> {
    return Frees<T> { v: t, k: [~(if b => n else => 3), 1] }
}

fn list_alone(n: i32, b: bool) -> AloneList {
    return AloneList { k: [n / (if b => 2 else => 3), 1] }
}

fn <T> list(t: T, n: i32, b: bool) -> List<T> {
    return List<T> { v: t, k: [n / (if b => 2 else => 3), 1] }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"quotient {quotient_alone(5, true).k} {quotient(&y, 5, true).k}")
    println(f"quotient {quotient_alone(5, false).k} {quotient(&y, 5, false).k}")
    println(f"flipped {flipped_alone(5, true).k} {flipped(&y, 5, true).k}")
    println(f"flipped {flipped_alone(5, false).k} {flipped(&y, 5, false).k}")
    println(
        f"fraction {fraction_alone(0.1, true).k} {fraction(&y, 0.1, true).k}",
    )

    println(
        f"fraction {fraction_alone(0.1, false).k} {fraction(&y, 0.1, false).k}",
    )

    println(f"beside {beside_alone(0.1, true).k} {beside(&y, 0.1, true).k}")
    println(f"beside {beside_alone(0.1, false).k} {beside(&y, 0.1, false).k}")
    println(f"tenths {tenths_alone(0.1, true).k} {tenths(&y, 0.1, true).k}")
    println(f"tenths {tenths_alone(0.1, false).k} {tenths(&y, 0.1, false).k}")
    println(
        f"halves {halves_alone(0.1, true).k[0]} {halves(&y, 0.1, true).k[0]}",
    )

    println(
        f"halves {halves_alone(0.1, false).k[0]} {halves(&y, 0.1, false).k[0]}",
    )

    println(f"frees {frees_alone(5, true).k[0]} {frees(&y, 5, true).k[0]}")
    println(f"frees {frees_alone(5, false).k[0]} {frees(&y, 5, false).k[0]}")
    println(f"list {list_alone(5, true).k[0]} {list(&y, 5, true).k[0]}")
    println(f"list {list_alone(5, false).k[0]} {list(&y, 5, false).k[0]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      quotient 2.5 2.5
// OUT-NEXT: quotient 1.6666666666666667 1.6666666666666667
// OUT-NEXT: flipped -6 -6
// OUT-NEXT: flipped -4 -4
// OUT-NEXT: fraction 0.3500000014901161 0.3500000014901161
// OUT-NEXT: fraction 0.6000000014901161 0.6000000014901161
// OUT-NEXT: beside 1.1000000014901161 1.1000000014901161
// OUT-NEXT: beside 3 3
// OUT-NEXT: tenths -0.020000000298023225 -0.020000000298023225
// OUT-NEXT: tenths -0.030000000447034835 -0.030000000447034835
// OUT-NEXT: halves 0.3500000014901161 0.3500000014901161
// OUT-NEXT: halves 0.6000000014901161 0.6000000014901161
// OUT-NEXT: frees -6 -6
// OUT-NEXT: frees -4 -4
// OUT-NEXT: list 2.5 2.5
// OUT-NEXT: list 1.6666666666666667 1.6666666666666667
