// A function's name under a cast is still the pointer of its own type: an entry
// that takes a `const T` parameter by value where the function takes a
// reference.

import std::io::println

struct P {
    var a: i32
    var b: i32
}

fn sum(const p: P) -> i32 {
    return p.a + p.b
}

fn main() -> i32 {
    var f = unsafe (sum as unsafe fn(P) -> i32)
    println(f"{unsafe f(P { a: 1, b: 2 })}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 3
