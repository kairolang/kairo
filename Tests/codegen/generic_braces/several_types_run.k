// Three specializations of one record, each with a number type of its own for a field of
// the braces in a generic body. A value that one of the types cannot hold, or an operator
// that it does not have, is no part of an instance for another type: 300 beside an i8
// field, a shift by 40 beside an i32 field, a division by zero beside a float. A row is
// the value from braces on each concrete type, then from the generic body.

import std::io::println

struct A32 { var k: i32 }
struct A64 { var k: i64 }
struct Real { var k: f64 }
struct Small { var k: i32? }

struct <T> Kind { var v: T; var k: i32 }
struct <T> Kind<*T> { var v: *T; var k: i64 }
struct <> Kind<bool> { var v: bool; var k: i8 }
struct <> Kind<f32> { var v: f32; var k: f64 }

struct <T> Long { var v: T; var k: i64 }
struct <T> Long<*T> { var v: *T; var k: i128 }
struct <> Long<bool> { var v: bool; var k: i32 }

struct <T> Float { var v: T; var k: f64 }
struct <T> Float<*T> { var v: *T; var k: f32 }
struct <> Float<bool> { var v: bool; var k: i32 }

/// One specialization has a nullable field.
struct <T> Some { var v: T; var k: i32 }
struct <T> Some<*T> { var v: *T; var k: f64 }
struct <> Some<bool> { var v: bool; var k: i32? }

fn <T> wide(t: T, b: bool) -> Kind<T> {
    return Kind<T> { v: t, k: 7 / (if b => 2 else => 3) + 300 }
}

fn <T> far(t: T, b: bool) -> Long<T> {
    return Long<T> { v: t, k: (if b => 1 << 40 else => 2) + 1 }
}

fn <T> zero(t: T, n: f32) -> Float<T> {
    return Float<T> { v: t, k: if n > 1.0 => 1 / 0 else => 1 / 4 }
}

fn <T> some(t: T, b: bool) -> Some<T> {
    return Some<T> { v: t, k: if b => 2147483647 else => 6 }
}

fn main() -> i32 {
    var y: i32 = 3
    var f: f32 = 1.5
    println(f"wide {A32 { k: 7 / 2 + 300 }.k} {wide(y, true).k}")
    println(f"wide {A64 { k: 7 / 2 + 300 }.k} {wide(&y, true).k}")
    println(f"wide {Real { k: 7 / 2 + 300 }.k} {wide(f, true).k}")
    println(
        f"far {A64 { k: (1 << 40) + 1 }.k} {far(y, true).k} {far(&y, true).k}",
    )

    println(f"zero {Real { k: 1 / 0 }.k} {zero(y, 2.0).k} {zero(&y, 2.0).k}")
    println(f"zero {Real { k: 1 / 4 }.k} {zero(y, 0.5).k} {zero(&y, 0.5).k}")
    println(
        f"some {A32 { k: 2147483647 }.k} {some(y, true).k} {some(&y, true).k}",
    )

    println(f"some {Small { k: 6 }.k ?? 0} {some(true, false).k ?? 0}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      wide 303 303
// OUT-NEXT: wide 303 303
// OUT-NEXT: wide 303.5 303.5
// OUT-NEXT: far 1099511627777 1099511627777 1099511627777
// OUT-NEXT: zero inf inf inf
// OUT-NEXT: zero 0.25 0.25 0.25
// OUT-NEXT: some 2147483647 2147483647 2147483647
// OUT-NEXT: some 6 6
