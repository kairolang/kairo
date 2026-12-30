// Two declarations of one generic record name the same fields in the same
// order with different sizes, so a layout that moves fields to save space may
// store them differently. Braces in a generic body give each field its value,
// and the values run in the order written, wherever each is stored. A
// control: the names are in one order, so matching by position passes too.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

struct <T> F {
    var a: u8  = 0
    var b: u8  = 0
    var c: u8  = 0
    var p: *T? = null
    fn F(self, n: i32) {
        self.a = 9
    }
}

struct <T> F<*T> {
    var a: u8  = 0
    var b: u64 = 0
    var c: u8  = 0
    var p: *T? = null
    fn F(self, n: i32) {
        self.a = 9
    }
}

fn <T> build(p: *T) -> F<T> {
    return F<T> { a: 1, b: 2, c: 3 }
}

fn <T> build_fx(p: *T) -> F<T> {
    return F<T> { a: step(1) as u8, b: step(2) as u8, c: step(3) as u8 }
}

fn main() -> i32 {
    var x: i32 = 5
    var y      = &x
    var g      = build(&x)
    println(f"primary {g.a} {g.b} {g.c}")
    var h = build(&y)
    println(f"partial {h.a} {h.b} {h.c}")
    var i = build_fx(&y)
    println(f"partial fx {seq} {i.a} {i.b} {i.c}")
    return 0
}

// OUT: primary 1 2 3
// OUT-NEXT: partial 1 2 3
// OUT-NEXT: partial fx 123 1 2 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
