// A default that runs code, of a field the braces leave out, has its turn
// between the values written before and after it: in a generic body, where the
// class is an aggregate, where it is built through a constructor, and where
// every declaration has one. The same braces at a concrete type are the control.

import std::io::println

fn n(x: i32) -> i32 {
    println(f"n{x}")
    return x
}

struct <T> P { var a: i32 = 0; var b: i32 = n(2); var c: i32 = 0 }
struct <T> P<*T> {
    var a: i32 = 0
    var b: i32 = n(2)
    var c: i32 = 0
    fn P(self, k: i32) { }
}

struct <T> S {
    var a: i32 = 0
    var b: i32 = n(2)
    var c: i32 = 0
    fn S(self, k: i32) { }
}

fn <T> of_p(t: T) -> i32 {
    var p = P<T> { a: n(1), c: n(3) }
    return p.a * 100 + p.b * 10 + p.c
}

fn <T> of_s(t: T) -> i32 {
    var s = S<T> { a: n(1), c: n(3) }
    return s.a * 100 + s.b * 10 + s.c
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"{of_p(1)}")
    println(f"{of_p(&x)}")
    println(f"{of_s(1)}")
    var p = P<*i32> { a: n(1), c: n(3) }
    println(f"{p.b}")
    return 0
}

// OUT: n1
// OUT-NEXT: n2
// OUT-NEXT: n3
// OUT-NEXT: 123
// OUT-NEXT: n1
// OUT-NEXT: n2
// OUT-NEXT: n3
// OUT-NEXT: 123
// OUT-NEXT: n1
// OUT-NEXT: n2
// OUT-NEXT: n3
// OUT-NEXT: 123
// OUT-NEXT: n1
// OUT-NEXT: n2
// OUT-NEXT: n3
// OUT-NEXT: 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
