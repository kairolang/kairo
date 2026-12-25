// A value in braces of a generic generator may yield: the generator stops in
// the middle of the initializer and goes on with the values after it, whichever
// declaration of the record serves the instance. What the values before it
// hold is still there.

import std::io::println

struct <T> F { var a: i32 = 0; var b: i32 = 0; var c: i32 = 0 }

struct <T> F<*T> {
    var c: i32 = 0
    var b: i32 = 0
    var a: i32 = 0
    fn F(self, n: i32) { }
}

fn step(n: i32) -> i32 {
    println(f"step {n}")
    return n
}

fn <T> each(t: T) -> yield i32 {
    var x = F<T> { a: step(1), b: ({ yield 10 2 }), c: step(3) }
    yield x.a * 100 + x.b * 10 + x.c
}

fn main() -> i32 {
    var x: i32 = 5
    for v in each(1) {
        println(f"primary {v}")
    }

    for v in each(&x) {
        println(f"partial {v}")
    }

    return 0
}

// OUT: step 1
// OUT-NEXT: primary 10
// OUT-NEXT: step 3
// OUT-NEXT: primary 123
// OUT-NEXT: step 1
// OUT-NEXT: partial 10
// OUT-NEXT: step 3
// OUT-NEXT: partial 123

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
