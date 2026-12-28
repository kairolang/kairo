// Braces in a generic body for two declarations of a record, in a file that imports
// nothing: what they name to hand a value to the field of either is written for the
// braces themselves, not only where a class or a library file needs it too.

struct <T> Pair { var a: i32; var b: f32; var c: [i32; 2] }
struct <T> Pair<*T> { var a: i64; var b: f64; var c: [i64; 2] }

fn next(n: *i32) -> i32 {
    *n = *n + 1
    return *n
}

fn <T> pair(t: T, n: i32) -> Pair<T> {
    var m = n
    return Pair<T> { a: next(&m), b: 0.5, c: [7, next(&m)] }
}

fn main() -> i32 {
    var y: i32 = 3
    var p      = pair(y, 40)
    var q      = pair(&y, 40)
    if p.a != 41 || p.b != 0.5 || p.c[0] != 7 || p.c[1] != 42 {
        return 1
    }

    if q.a != 41 || q.b != 0.5 || q.c[0] != 7 || q.c[1] != 42 {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
