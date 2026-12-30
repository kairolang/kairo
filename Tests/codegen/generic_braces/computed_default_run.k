// A field left out of braces takes its own default, and one that calls a
// function or reads a field before it is computed for the object being built:
// where the primary has it, where only a specialization does, and beside a
// specialization that keeps a field unset. A record like that compiles
// when no braces build it.

import std::io::println

fn n(x: i32) -> i32 {
    println(f"n{x}")
    return x
}

struct <T> P { var a: i32 = 3; var b: i32 = a + 1; var c: i32 = n(7) }
struct <T> P<*T> { var q: *i32; var a: i32 = 0; var b: i32 = 0; var c: i32 = 0 }

struct <T> S { var a: i32 = 1; var b: i32 = 2 }
struct <T> S<*T> {
    var a: i32 = 1
    var b: i32 = a * 10
    fn S(self, k: i32) { }
}

struct <T> Idle { var a: i32 = 3; var b: i32 = a + 1 }
struct <T> Idle<*T> { var q: *i32; var a: i32 = 0 }

fn <T> of_p(t: T) -> P<T> {
    return P<T> { a: 5 }
}

fn <T> of_s(t: T) -> S<T> {
    return S<T> { a: 4 }
}

fn main() -> i32 {
    var x: i32 = 5
    var p      = of_p(1)
    println(f"p {p.a} {p.b} {p.c}")
    var s = of_s(1)
    println(f"s {s.a} {s.b}")
    var r = of_s(&x)
    println(f"r {r.a} {r.b}")
    var i = Idle<i32>()
    println(f"i {i.a} {i.b}")
    return 0
}

// OUT: n7
// OUT-NEXT: p 5 6 7
// OUT-NEXT: s 4 2
// OUT-NEXT: r 4 40
// OUT-NEXT: i 3 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
