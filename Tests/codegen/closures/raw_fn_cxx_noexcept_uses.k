// A C++ `noexcept` function pointer is a plain `unsafe fn`: it meets one in a
// record's argument, a list, a tuple, a deduced `T` and a field's address, and
// picks the `unsafe fn` overload.

ffi "c++" import "raw_fn_cxx_noexcept_uses.hh"

import std::io::println

struct <T> Hold {
    pub var v: T
}

fn twice(x: i32) -> i32 {
    return 2 * x
}

fn call(f: unsafe fn(i32) -> i32, x: i32) -> i32 {
    return unsafe f(x)
}

fn in_record(h: *Hold<unsafe fn(i32) -> i32>) -> i32 {
    return call(h->v, 1)
}

fn in_slice(xs: [unsafe fn(i32) -> i32;]) -> i32 {
    return call(xs[0], 2) + call(xs[1], 2)
}

fn in_tuple(t: (unsafe fn(i32) -> i32, i32)) -> i32 {
    return call(t.0, t.1)
}

fn <T> pick(c: bool, a: T, b: T) -> T {
    return if (c) => a else => b
}

fn place(q: *QuietHolder) -> *unsafe fn(i32) -> i32 {
    return &q->f
}

fn which(f: unsafe fn(i32) -> i32) -> i32 {
    return 1
}

fn which(f: fn(i32) -> i32) -> i32 {
    return 2
}

fn main() -> i32 {
    var v: unsafe fn(i32) -> i32 = twice
    var h  = Hold { v: get_quiet() }
    var xs = [get_quiet(), v]
    var t  = (get_quiet(), 3)
    var q  = QuietHolder { f: twice }
    println(f"{in_record(&h)} {in_slice(xs)} {in_tuple(t)}")
    println(f"{call(pick(true, get_quiet(), v), 4)} {call(pick(false, get_quiet(), v), 4)}")
    println(f"{call(*place(&q), 5)} {which(get_quiet())} {which(q.f)}")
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
// CHECK: 101 106 103
// CHECK-NEXT: 104 8
// CHECK-NEXT: 10 1 1
