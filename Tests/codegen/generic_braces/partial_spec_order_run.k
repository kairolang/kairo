// Braces in a generic body give each field the value written for its name,
// whichever declaration serves the instance. The partial specialization
// declares its fields in another order than the primary, and both have a
// constructor, so braces build each through a constructor. The same braces at
// each concrete type are the control.

import std::io::println

struct <T> F {
    var a: u32 = 0
    var b: u32 = 0
    fn F(self, n: T) {
        self.a = 9
        self.b = 9
    }
}

struct <T> F<*T> {
    var b: u32 = 0
    var a: u32 = 0
    fn F(self, n: *T) {
        self.a = 9
        self.b = 9
    }
}

fn <T> build(p: T) -> F<T> {
    return F<T> { a: 1, b: 2 }
}

fn main() -> i32 {
    var x: i32 = 5
    var g      = build(x)
    println(f"primary {g.a} {g.b}")
    var h = build(&x)
    println(f"partial {h.a} {h.b}")
    var i = F<i32> { a: 1, b: 2 }
    println(f"concrete primary {i.a} {i.b}")
    var j = F<*i32> { a: 1, b: 2 }
    println(f"concrete partial {j.a} {j.b}")
    return 0
}

// OUT: primary 1 2
// OUT-NEXT: partial 1 2
// OUT-NEXT: concrete primary 1 2
// OUT-NEXT: concrete partial 1 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
