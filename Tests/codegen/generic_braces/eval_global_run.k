// A constant built by a generic `eval` function from braces: each value is in
// the field of its name in every instance, at compile time.

import std::io::println

struct <T> F {
    var a: u32 = 0
    var b: u32 = 0
    eval fn F(self, n: i32) {
        self.a = 9
        self.b = 9
    }
}

struct <T> F<*T> {
    var b: u32 = 0
    var a: u32 = 0
    eval fn F(self, n: i32) {
        self.a = 9
        self.b = 9
    }
}

eval fn <T> build() -> F<T> {
    return F<T> { a: 1, b: 2 }
}

eval G: F<i32>  = build<i32>()
eval H: F<*i32> = build<*i32>()

fn main() -> i32 {
    println(f"primary {G.a} {G.b}")
    println(f"partial {H.a} {H.b}")
    return 0
}

// OUT: primary 1 2
// OUT-NEXT: partial 1 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
