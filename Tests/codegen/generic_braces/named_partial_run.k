// Braces that name a partial specialization by its pattern (`F<*T>`), in a
// body generic over T, are matched against its fields and not the primary's: a
// field only it has gets its value, with a constructor or without one, and
// where the primary is only declared. A full specialization that serves some
// of the instances gives each value to the field of its name too.

import std::io::println

struct <T> F {
    var a: i32 = 0
    fn F(self, n: i32) { }
}

struct <T> F<*T> {
    var z: i32 = 0
    var a: i32 = 0
    fn F(self, n: i32) { }
}

struct <> F<*bool> {
    var a: i32 = 0
    var z: i32 = 0
    fn F(self, n: i32) { }
}

struct <T> Plain { var a: i32 = 0 }
struct <T> Plain<*T> { var z: i32 = 0; var a: i32 = 0 }

// only declared
struct <T, V> Open

struct <T, V> Open<*T, V> {
    var a: i32 = 0
    var b: i32 = 0
    fn Open(self, n: i32) { }
}

fn <T> ctor(t: *T) -> F<*T> {
    return F<*T> { z: 1, a: 2 }
}

fn <T> plain(t: *T) -> Plain<*T> {
    return Plain<*T> { z: 1, a: 2 }
}

fn <T> open(t: *T, n: i32) -> i32 {
    var f = Open<*T, i32> { a: ({ if n < 0 { return 77 } n }), b: 2 }
    return f.a * 10 + f.b
}

fn main() -> i32 {
    var x: i32 = 5
    var y      = true
    var h      = ctor(&x)
    println(f"partial {h.z} {h.a}")
    var g = ctor(&y)
    println(f"full {g.z} {g.a}")
    var p = plain(&x)
    println(f"plain {p.z} {p.a}")
    println(f"open {open(&x, 1)} {open(&x, -1)}")
    return 0
}

// OUT: partial 1 2
// OUT-NEXT: full 1 2
// OUT-NEXT: plain 1 2
// OUT-NEXT: open 12 77

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
