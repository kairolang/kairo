// `unsafe f` names `f`: a function declared `unsafe` that cannot unwind converts
// to `@unwind(never) unsafe fn` by that name.

import std::io::println

fn quiet(x: i32) unsafe -> i32 {
    return x * 2
}

fn call(f: @unwind(never) unsafe fn(i32) -> i32) -> i32 {
    return unsafe f(3)
}

fn main() -> i32 {
    var z: @unwind(never) unsafe fn(i32) -> i32 = unsafe quiet
    println(f"{call(unsafe quiet)} {unsafe z(4)}")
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
// CHECK: 6 8
