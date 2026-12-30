// A C function of a header, which has no exception specification, goes to an
// `@unwind(never) unsafe fn` by its name, at every optimization level and under
// -funwind. The header's facts it depends on are the ones the import recorded.

ffi "c" import "raw_fn_never_c_name.h"

import std::io::println

fn call(f: @unwind(never) unsafe fn(i32) -> i32, x: i32) -> i32 {
    return unsafe f(x)
}

fn main() -> i32 {
    var g: @unwind(never) unsafe fn(i32) -> i32 = twice_c
    var h = held_make()
    println(f"{call(twice_c, 4)} {unsafe g(5)} {unsafe h.act(6)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 8 10 12
