// Braces that name a partial specialization in a generic body run their
// values in the order written, also where the specialization stores a field
// first that the primary does not have.

import std::io::println

fn n(x: i32) -> i32 {
    println(f"n{x}")
    return x
}

struct <T> F {
    var a: i32 = 0
    fn F(self, k: i32) { }
}

struct <T> F<*T> {
    var z: i32 = 0
    var a: i32 = 0
    fn F(self, k: i32) { }
}

fn <T> make(t: *T) -> F<*T> {
    return F<*T> { a: n(1), z: n(2) }
}

fn main() -> i32 {
    var x: i32 = 5
    var f      = make(&x)
    println(f"{f.z} {f.a}")
    return 0
}

// OUT: n1
// OUT-NEXT: n2
// OUT-NEXT: 2 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
