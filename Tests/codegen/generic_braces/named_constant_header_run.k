// A constant of a C++ header as an arm with an operator around it, in braces of a generic
// body: `const`, `static const` and `constexpr`, of the header itself, of a class and of
// a namespace, and those of a C header. The field is wider in the specialization, and
// takes the number both types come to.

ffi "c" import "inputs/named_constants_c.h"
ffi "c++" import "inputs/named_constants.hh"

import std::io::println

struct <T> Whole { var v: T; var a: i32; var b: i32; var c: i32 }
struct <T> Whole<*T> { var v: *T; var a: i64; var b: i64; var c: i64 }
struct <T> Half { var v: T; var a: f32; var b: f32 }
struct <T> Half<*T> { var v: *T; var a: f64; var b: f64 }

fn <T> of_header(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => plain else => 3),
        b: (match q { case 1 => hidden default => 3 }) + 1,
        c: 1 + (if b => computed else => 3),
    }
}

fn <T> inside(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => Counted::count else => 3),
        b: (match q { case 1 => Counted::joined default => 3 }) + 1,
        c: 1 + (if b => counts::inner else => 3),
    }
}

fn <T> fraction(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => half else => 0.25),
        b: (match q { case 1 => half default => 0.25 }) + 1.5,
    }
}

fn <T> of_c(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => c_count else => 3),
        b: (match q { case 1 => c_count default => 3 }) + 1,
        c: 1 + (if b => c_count * 2 else => 3),
    }
}

fn <T> fraction_of_c(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => c_half else => 0.25),
        b: (match q { case 1 => c_half default => 0.25 }) + 1.5,
    }
}

fn main() -> i32 {
    var y: i32 = 3
    for i in 1..=2 {
        var h = of_header(&y, i == 1, i)
        println(f"header {h.a} {h.b} {h.c}")
        var n = inside(&y, i == 1, i)
        println(f"inside {n.a} {n.b} {n.c}")
        var f = fraction(&y, i == 1, i)
        println(f"fraction {f.a} {f.b}")
        var c = of_c(&y, i == 1, i)
        println(f"of C {c.a} {c.b} {c.c}")
        var g = fraction_of_c(&y, i == 1, i)
        println(f"fraction of C {g.a} {g.b}")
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
// OUT:      header 7 7 7
// OUT-NEXT: inside 7 7 7
// OUT-NEXT: fraction 2 2
// OUT-NEXT: of C 7 7 13
// OUT-NEXT: fraction of C 2 2
// OUT-NEXT: header 4 4 4
// OUT-NEXT: inside 4 4 4
// OUT-NEXT: fraction 1.75 1.75
// OUT-NEXT: of C 4 4 4
// OUT-NEXT: fraction of C 1.75 1.75
