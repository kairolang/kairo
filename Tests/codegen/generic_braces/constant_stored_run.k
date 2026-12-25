// A constant in braces of a generic body whose value is stored before the braces are
// built, by a `try` or by fields in another order, has been worked out in the type of
// the first declaration's field. A wider float of a specialization takes it where
// the narrower one holds it exactly.

import std::io::println

struct Bad { }

fn check(q: i32) panic(Bad) -> bool {
    if q == 9 {
        panic Bad { }
    }

    return q == 1
}

struct <T> Quad { var v: T; var k: f128 }
struct <T> Quad<*T> { var v: *T; var k: f256 }
struct <T> Tiny { var v: T; var k: f8e4m3 }
struct <T> Tiny<*T> { var v: *T; var k: f32 }

fn <T> tried(t: T, q: i32) -> Quad<T> {
    return Quad<T> { v: t, k: (try (if check(q) => 0.25 else => 0.5) catch => 3) }
}

fn <T> ahead(t: T, q: i32) -> Quad<T> {
    return Quad<T> { k: (if q == 1 => 0.25 else => 0.5), v: t }
}

fn <T> tiny(t: T, q: i32) -> Tiny<T> {
    return Tiny<T> { v: t, k: (try (if check(q) => 0.25 else => 0.5) catch => 3) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"tried {tried(&y, 1).k} {tried(&y, 2).k} {tried(&y, 9).k}")
    println(f"ahead {ahead(&y, 1).k} {ahead(&y, 2).k}")
    println(f"tiny {tiny(&y, 1).k} {tiny(&y, 2).k} {tiny(&y, 9).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      tried 0.25 0.5 3
// OUT-NEXT: ahead 0.25 0.5
// OUT-NEXT: tiny 0.25 0.5 3
