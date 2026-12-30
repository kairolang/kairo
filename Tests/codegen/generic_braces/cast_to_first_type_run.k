// A cast in braces of a generic body that keeps a value in the type of the first
// declaration's field, where a specialization gives the field a wider one: on an
// operator, on an element of a list, on an arm and on a block. The cast decides the
// number, so none of them is called redundant, nor is one for a field that has the same
// type in every declaration here: another file may add one. In braces of a plain record
// it still is.

import std::io::println

struct <T> Whole { var v: T; var k: i32; var j: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64; var j: i32 }
struct <T> Half { var v: T; var k: f32 }
struct <T> Half<*T> { var v: *T; var k: f64 }
struct <T> List { var v: T; var k: [i32; 2] }
struct <T> List<*T> { var v: *T; var k: [i64; 2] }
struct Plain { var j: i32 }

fn <T> whole(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: (n + (if b => 2 else => 3)) as i32, j: 0 }
}

fn <T> half(t: T, f: f32, b: bool) -> Half<T> {
    return Half<T> { v: t, k: (f + (if b => 1 else => 2)) as f32 }
}

fn <T> list(t: T, n: i32, b: bool) -> List<T> {
    return List<T> { v: t, k: [(n * (if b => 2 else => 3)) as i32, 1] }
}

fn <T> arm(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: if b => (n + 1) as i32 else => 3, j: 0 }
}

fn <T> block(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: ({ var m = n; m + (if b => 2 else => 3) }) as i32, j: 0 }
}

fn <T> every(t: T, n: i32) -> Whole<T> {
    return Whole<T> { v: t, k: 1, j: (n + 1) as i32 }
}

fn <T> plain(t: T, n: i32) -> Plain {
    return Plain { j: (n + 1) as i32 }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"whole {whole(&y, 5, true).k} {whole(y, 5, true).k}")
    println(f"half {half(&y, 1.5, true).k} {half(y, 1.5, true).k}")
    println(f"list {list(&y, 5, true).k[0]} {list(y, 5, true).k[0]}")
    println(f"arm {arm(&y, 5, true).k} {arm(y, 5, true).k}")
    println(f"block {block(&y, 5, true).k} {block(y, 5, true).k}")
    println(f"every {every(&y, 5).j} {every(y, 5).j}")
    println(f"plain {plain(y, 5).j}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --implicit-check-not='SC031W'
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// CHECK:    :43:24: warning [SC031W]: redundant cast: 'i32' converts to 'i32' implicitly
// OUT:      whole 7 7
// OUT-NEXT: half 2.5 2.5
// OUT-NEXT: list 10 10
// OUT-NEXT: arm 6 6
// OUT-NEXT: block 7 7
// OUT-NEXT: every 6 6
// OUT-NEXT: plain 6
