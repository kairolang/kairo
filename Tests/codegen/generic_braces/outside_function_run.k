// Braces on a dependent type that stand in no function body: the value of a
// static field, the default of a parameter and the default of a field, where the
// class is an aggregate at one instance and has a constructor at the other.

import std::io::println

struct <T> D { var a: i32 = 0; var b: i32 = 0 }
struct <T> D<*T> {
    var b: i32 = 0
    var a: i32 = 0
    fn D(self, n: i32) { }
}

class <T> H {
    pub static d: D<T> = D<T> { a: 1, b: 2 }
    pub var    e: D<T> = D<T> { a: 3, b: 4 }
}

fn <T> f(t: T, d: D<T> = D<T> { a: 5, b: 6 }) -> i32 {
    return d.a * 10 + d.b
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"{H<i32>::d.a} {H<i32>::d.b} {H<*i32>::d.a} {H<*i32>::d.b}")
    var h = H<i32> { }
    var g = H<*i32> { }
    println(f"{h.e.a} {h.e.b} {g.e.a} {g.e.b}")
    println(f"{f(1)} {f(&x)}")
    return 0
}

// OUT: 1 2 1 2
// OUT-NEXT: 3 4 3 4
// OUT-NEXT: 56 56

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
