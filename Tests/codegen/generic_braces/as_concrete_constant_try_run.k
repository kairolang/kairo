// A `try` over constants in braces of a generic body, alone and with an operator around
// it. The value is worked out in the type of the specialization's field, as in braces on
// the concrete type: 0.1 is the f128 nearest to it, 1 + 0.2 the f64 nearest to 1.2.

import std::io::println

struct Bad { }

fn check(q: i32) panic(Bad) -> bool {
    if q == 9 {
        panic Bad { }
    }

    return q == 1
}

struct AloneHalf { var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct AloneQuad { var k: f128 }
struct <T> Quad { var v: T; var k: f64 }
struct <T> Quad<*T> { var v: *T; var k: f128 }

fn plain_alone(q: i32) -> AloneQuad {
    return AloneQuad { k: (try (if check(q) => 0.2 else => 0.3) catch => 0.1) }
}

fn <T> plain(t: T, q: i32) -> Quad<T> {
    return Quad<T> { v: t, k: (try (if check(q) => 0.2 else => 0.3) catch => 0.1) }
}

fn added_alone(q: i32) -> AloneHalf {
    return AloneHalf { k: 1 + (try (if check(q) => 0.2 else => 0.3) catch => 0.1) }
}

fn <T> added(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: 1 + (try (if check(q) => 0.2 else => 0.3) catch => 0.1) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"plain {plain_alone(1).k} {plain(&y, 1).k}")
    println(f"plain {plain_alone(2).k} {plain(&y, 2).k}")
    println(f"plain {plain_alone(9).k} {plain(&y, 9).k}")
    println(f"added {added_alone(1).k} {added(&y, 1).k}")
    println(f"added {added_alone(2).k} {added(&y, 2).k}")
    println(f"added {added_alone(9).k} {added(&y, 9).k}")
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
// OUT:      plain 0.2 0.2
// OUT-NEXT: plain 0.3 0.3
// OUT-NEXT: plain 0.1 0.1
// OUT-NEXT: added 1.2 1.2
// OUT-NEXT: added 1.3 1.3
// OUT-NEXT: added 1.1 1.1
