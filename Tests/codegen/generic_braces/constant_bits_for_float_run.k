// A shift, an operator on bits and `%` of constants around a choice, in braces of a
// generic body, where the specialization gives the field a float. A float has none of
// the three: the number is the one the integers give, converted.

import std::io::println

struct <T> Real { var v: T; var a: i32; var b: i32; var c: i32 }
struct <T> Real<*T> { var v: *T; var a: f64; var b: f64; var c: f64 }

fn <T> chosen(t: T, b: bool) -> Real<T> {
    return Real<T> {
        v: t,
        a: 1 << (if b => 5 else => 3),
        b: 7 & (if b => 5 else => 3),
        c: (if b => 7 else => 9) % 4,
    }
}

fn <T> matched(t: T, q: i32) -> Real<T> {
    return Real<T> {
        v: t,
        a: 1 << (match q { case 1 => 5 default => 3 }),
        b: (match q { case 1 => 5 default => 3 }) & 7,
        c: 7 % (match q { case 1 => 4 default => 5 }),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    for i in 1..=2 {
        var p = chosen(&y, i == 1)
        println(f"chosen {p.a} {p.b} {p.c}")
        var q = matched(&y, i)
        println(f"matched {q.a} {q.b} {q.c}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      chosen 32 5 3
// OUT-NEXT: matched 32 5 3
// OUT-NEXT: chosen 8 3 1
// OUT-NEXT: matched 8 3 2
