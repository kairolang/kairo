// A literal in braces of a generic body goes to a field that is narrower in the
// specialization serving the instance, an aggregate or built through a
// constructor: it fits, so it is no narrowing. An array's elements too.

import std::io::println

struct <T> N { var a: i32 = 0; var v: [i32; 2] = [0, 0]; var k: i32 = 1 }
struct <> N<bool> { var a: i8 = 0; var v: [i8; 2] = [0, 0]; var k: i32 = 1 }
struct <T> N<*T> {
    var k: i32      = 1
    var a: i8       = 0
    var v: [i16; 2] = [0, 0]
    fn N(self, n: i32) { }
}

fn <T> of(t: T) -> string {
    var p = N<T> { a: 5, v: [6, 7], k: 8 }
    return f"{p.a as i32} {p.v[0] as i32} {p.v[1] as i32} {p.k}"
}

fn main() -> i32 {
    var x: i32 = 5
    println(of(1))
    println(of(true))
    println(of(&x))
    return 0
}

// OUT: 5 6 7 8
// OUT-NEXT: 5 6 7 8
// OUT-NEXT: 5 6 7 8

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
