// A field whose type can be neither copied nor moved is built where it stands
// by braces in a generic body, through the constructor each declaration of the
// record is built by, and at an instance a declaration without one serves. A
// value written before it runs first.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

class Pin {
    pub var v: i32
    fn Pin(self, v: i32) {
        self.v = v
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct <T> F {
    var a: i32 = 0
    var p: Pin = Pin(0)
    var b: i32 = 0
    fn F(self, n: i32) { }
}

struct <T> F<*T> {
    var p: Pin = Pin(0)
    var b: i32 = 0
    var a: i32 = 0
    fn F(self, n: i32) { }
}

struct <> F<bool> {
    var a: i32 = 0
    var p: Pin = Pin(0)
    var b: i32 = 0
}

fn <T> build(t: T) -> F<T> {
    return F<T> { a: step(1), p: Pin(step(2)), b: step(3) }
}

fn main() -> i32 {
    var x: i32 = 5
    var g      = build(x)
    println(f"primary {seq} {g.a} {g.p.v} {g.b}")
    seq = 0
    var h = build(&x)
    println(f"partial {seq} {h.a} {h.p.v} {h.b}")
    seq = 0
    var i = build(true)
    println(f"full {seq} {i.a} {i.p.v} {i.b}")
    return 0
}

// OUT: primary 123 1 2 3
// OUT-NEXT: partial 123 1 2 3
// OUT-NEXT: full 123 1 2 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
