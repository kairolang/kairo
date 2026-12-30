// An `@unwind(never)` pointer goes to a plain `unsafe fn` parameter by a
// conversion, whether the parameter is concrete or its `T` is deduced: a generic
// overload is no better than a concrete one of the same type.

import std::io::println

fn <T> plain(f: unsafe fn(T) -> T) -> i32 {
    return 1
}

fn plain(f: unsafe fn(i32) -> i32) -> i32 {
    return 2
}

fn <T> strict_(f: @unwind(never) unsafe fn(T) -> T) -> i32 {
    return 1
}

fn strict_(f: unsafe fn(i32) -> i32) -> i32 {
    return 2
}

fn <T> loose(f: unsafe fn(T) -> T, x: T) -> T {
    return unsafe f(x)
}

fn twice(x: i32) -> i32 {
    return 2 * x
}

fn main() -> i32 {
    var v: unsafe fn(i32) -> i32 = twice
    var q: @unwind(never) unsafe fn(i32) -> i32 = twice
    println(f"{plain(q)} {plain(v)} {strict_(q)} {strict_(v)} {loose(q, 4)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 2 2 1 2 8
