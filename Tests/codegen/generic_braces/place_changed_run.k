// A place read in braces of a generic body has the value it had where it is
// written, also when a later value changes it: a number, and a class object. In
// an aggregate and through a constructor.

import std::io::println

struct V { var k: i32 = 0 }

struct <T> P { var a: i32 = 0; var v: V = V { }; var b: i32 = 0 }
struct <T> P<*T> {
    var a: i32 = 0
    var v: V   = V { }
    var b: i32 = 0
    fn P(self, n: i32) { }
}

struct <T> Q { var a: i32 = 0; var b: i32 = 0 }
struct <T> Q<*T> {
    var a: i32 = 0
    var b: i32 = 0
    fn Q(self, n: i32) { }
}

fn <T> number(t: T, n: i32) -> i32 {
    var i = n
    var p = P<T> { a: i, b: ({ i = 9; 1 }) }
    return p.a * 100 + p.b * 10 + i
}

fn <T> object(t: T, n: i32) -> i32 {
    var x = V { k: n }
    var p = P<T> { v: x, b: ({ x.k = 9; 1 }) }
    return p.v.k * 100 + p.b * 10 + x.k
}

/// The later value leaves, so it runs where it is written.
fn <T> leaves(t: T, n: i32) -> i32 {
    var i = n
    var p = Q<T> { a: i, b: ({ i = 9; if n > 5 { return 7 } 1 }) }
    return p.a * 100 + p.b * 10 + i
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"{number(1, 4)} {number(&x, 4)}")
    println(f"{object(1, 4)} {object(&x, 4)}")
    println(f"{leaves(1, 4)} {leaves(&x, 4)} {leaves(&x, 6)}")
    return 0
}

// OUT: 419 419
// OUT-NEXT: 419 419
// OUT-NEXT: 419 419 7

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
