// A constant in braces of a generic body that is stored ahead of them, as the value of a
// `try` or beside one that leaves the function. It is worked out in the type of the
// specialization's field, as in braces on the concrete type: 0.1 for an f64 field is
// 0.1.

import std::io::println

struct Bad { }

fn may(n: i32) panic(Bad) -> f32 {
    if n < 0 {
        panic Bad { }
    }

    return 1.5
}

struct AloneHalf { var v: *i32; var k: f64 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct AloneLate { var v: *i32; var k: f64; var j: i32 }
struct <T> Late { var v: T; var k: f32; var j: i32 }
struct <T> Late<*T> { var v: *T; var k: f64; var j: i32 }

fn caught_alone(t: *i32, q: i32) -> AloneHalf {
    return AloneHalf { v: t, k: try may(q) catch => 0.1 }
}

fn <T> caught(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: try may(q) catch => 0.1 }
}

fn arm_alone(t: *i32, q: i32) -> AloneHalf {
    return AloneHalf { v: t, k: if q == 9 => 1.5 else => try may(q) catch => 0.1 }
}

fn <T> arm(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: if q == 9 => 1.5 else => try may(q) catch => 0.1 }
}

fn matched_alone(t: *i32, q: i32) -> AloneHalf {
    return AloneHalf { v: t, k: match q { case 9 => 1.5 default => try may(q) catch => 0.1 } }
}

fn <T> matched(t: T, q: i32) -> Half<T> {
    return Half<T> { v: t, k: match q { case 9 => 1.5 default => try may(q) catch => 0.1 } }
}

fn left_alone(t: *i32, q: i32) -> AloneLate {
    return AloneLate {
        v: t,
        j: q,
        k: ({ if q > 7 { return AloneLate { v: t, j: q, k: 0.25 } } 0.1 }),
    }
}

fn <T> left(t: T, q: i32) -> Late<T> {
    return Late<T> { v: t, j: q, k: ({ if q > 7 { return Late<T> { v: t, j: q, k: 0.25 } } 0.1 }) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"caught {caught_alone(&y, -1).k} {caught(&y, -1).k}")
    println(f"caught {caught_alone(&y, 1).k} {caught(&y, 1).k}")
    println(f"arm {arm_alone(&y, -1).k} {arm(&y, -1).k}")
    println(f"arm {arm_alone(&y, 9).k} {arm(&y, 9).k}")
    println(f"matched {matched_alone(&y, -1).k} {matched(&y, -1).k}")
    println(f"matched {matched_alone(&y, 9).k} {matched(&y, 9).k}")
    println(f"left {left_alone(&y, 1).k} {left(&y, 1).k}")
    println(f"left {left_alone(&y, 9).k} {left(&y, 9).k}")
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
// OUT:      caught 0.1 0.1
// OUT-NEXT: caught 1.5 1.5
// OUT-NEXT: arm 0.1 0.1
// OUT-NEXT: arm 1.5 1.5
// OUT-NEXT: matched 0.1 0.1
// OUT-NEXT: matched 1.5 1.5
// OUT-NEXT: left 0.1 0.1
// OUT-NEXT: left 0.25 0.25
