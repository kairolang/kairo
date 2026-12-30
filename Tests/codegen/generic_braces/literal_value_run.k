// A literal in braces of a generic body is the number written, whatever type the
// record's own declaration gives the field: a float there does not round it for
// a specialization whose field holds it whole, in an aggregate or through a
// constructor.

import std::io::println

struct <T> P { var a: f32 = 0.0 }
struct <> P<bool> { var a: i32 = 0 }

struct <T> P<*T> {
    var a: i32 = 0
    fn P(self, n: i32) { }
}

struct <T> Q { var a: f64 = 0.0; var b: f32 = 0.0; var c: i32 = 0 }
struct <> Q<bool> { var a: i64 = 0; var b: f64 = 0.0; var c: f64 = 0.0 }

struct <T> Q<*T> {
    var a: i64 = 0
    var b: f64 = 0.0
    var c: f64 = 0.0
    fn Q(self, n: i32) { }
}

struct <T> H { var a: f16 = 0.0 }
struct <> H<bool> { var a: i32 = 0 }

struct <T> H<*T> {
    var a: i32 = 0
    fn H(self, n: i32) { }
}

fn <T> p(t: T) -> P<T> {
    return P<T> { a: 16777217 }
}

fn <T> q(t: T) -> Q<T> {
    return Q<T> { a: 9007199254740993, b: 0.1, c: 7 }
}

fn <T> h(t: T) -> H<T> {
    return H<T> { a: 2049 }
}

fn main() -> i32 {
    var z: i32 = 0
    println(f"{p(true).a} {p(&z).a}")
    var b = q(true)
    var c = q(&z)
    println(f"{b.a} {b.b == 0.1} {b.c} / {c.a} {c.b == 0.1} {c.c}")
    println(f"{h(true).a} {h(&z).a}")
    println(f"{p(1).a == 16777217 as f32} {q(1).b == 0.1f32}")
    return 0
}

// OUT:      16777217 16777217
// OUT-NEXT: 9007199254740993 true 7 / 9007199254740993 true 7
// OUT-NEXT: 2049 2049
// OUT-NEXT: true true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
