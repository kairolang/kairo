// A constant in braces of a generic body that is stored ahead of them, as the value of a
// `try` or as one that an arm around it picks. It is worked out in the type of the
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

fn main() -> i32 {
    var y: i32 = 3
    println(f"caught {caught_alone(&y, -1).k} {caught(&y, -1).k}")
    println(f"caught {caught_alone(&y, 1).k} {caught(&y, 1).k}")
    println(f"arm {arm_alone(&y, -1).k} {arm(&y, -1).k}")
    println(f"arm {arm_alone(&y, 9).k} {arm(&y, 9).k}")
    println(f"matched {matched_alone(&y, -1).k} {matched(&y, -1).k}")
    println(f"matched {matched_alone(&y, 9).k} {matched(&y, 9).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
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
