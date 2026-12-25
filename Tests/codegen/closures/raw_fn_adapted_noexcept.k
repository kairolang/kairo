// The entry made for a function whose pointer needs adapting is `noexcept` where
// no exception leaves the function: an imported `noexcept` one, and any at an
// `@unwind(never)` parameter, a generic one included.

ffi "c++" import "raw_fn_adapted_noexcept.hh"

import std::io::println

struct P {
    var a: i32
    var b: i32
}

fn sum(const p: P) -> i32 {
    return p.a + p.b
}

fn <T> apply(f: @unwind(never) unsafe fn(T) -> i32, x: T) -> i32 {
    unsafe {
        return f(x)
    }
}

static value: fn(u64) -> u64 = adapted_wide

fn main() -> i32 {
    var raw: @unwind(never) unsafe fn(u64) -> u64 = adapted_wide
    println(f"{apply(sum, P { a: 1, b: 2 })} {value(4)} {unsafe raw(5)}")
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
// CHECK: 3 4 5
