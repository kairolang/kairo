// An unsafe cast is the program's word that no exception leaves a function: to an
// `@unwind(never) unsafe fn`, or to a nullable one as the diagnostic for the
// refused conversion says. The cast of a function's name keeps the entry its
// type needs, which takes a `const T` parameter by value.

import std::io::println

struct P {
    var a: i32
    var b: i32
}

@unwind
fn product(const p: P) -> i32 {
    return p.a * p.b
}

fn twice(x: i32) -> i32 {
    return 2 * x
}

fn main() -> i32 {
    var f = unsafe (product as @unwind(never) unsafe fn(P) -> i32)
    println(f"{unsafe f(P { a: 3, b: 4 })}")

    var a: unsafe fn(i32) -> i32 = twice
    var b = unsafe (a as (@unwind(never) unsafe fn(i32) -> i32)?)
    if b? {
        println(f"{unsafe b(3)}")
    }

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
// RUN: %kairo %s -O0 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 12
// CHECK-NEXT: 6
