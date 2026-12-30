// The same for a function whose parameter is a record that has no layout, or no one
// specialization, for the type no instance takes.

import std::io::println

struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }
struct <T> Padded { var t: T; var pad: [u8; 7 - sizeof T] }
struct <T, U> Pair { var t: T; var u: U }
struct <T> Pair<T, i64> { var t: T; var u: i64 }
struct <U> Pair<i64, U> { var t: i64; var u: U }

fn <T> padded(t: T) -> Padded<T> {
    return Padded<T> { t: t, pad: [1, 2, 3] }
}

fn <T> unpadded(const p: Padded<T>) -> T {
    return p.t
}

fn <T> paired(t: T) -> Pair<T, T> {
    return Pair<T, T> { t: t, u: t }
}

fn <T> first(const p: Pair<T, T>) -> T {
    return p.t
}

fn <T> layout(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: unpadded(padded(3)) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> choice(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: first(paired(3)) + (if n > 3 => 2147483647 else => 1) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"{layout(y, 1).k} {layout(true, 1).k}")
    println(f"{choice(y, 1).k} {choice(true, 1).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      4 4
// OUT-NEXT: 4 4
