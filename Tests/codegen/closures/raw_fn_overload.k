// Of two overloads that differ only in `@unwind(never)`, a function that cannot
// unwind takes the `@unwind(never)` one; any other value takes the one that may
// unwind, and under -funwind so does a function not marked `@unwind(never)`. A
// raw pointer of either kind takes an `unsafe fn` overload over a `fn` one.

import std::io::println

fn which(f: unsafe fn(i32) -> i32) -> i32 {
    return 1
}

fn which(f: @unwind(never) unsafe fn(i32) -> i32) -> i32 {
    return 2
}

fn <T> deduced(f: @unwind(never) unsafe fn(T) -> T) -> i32 {
    return 1
}

fn deduced(f: unsafe fn(i32) -> i32) -> i32 {
    return 2
}

fn held(f: unsafe fn(i32) -> i32) -> i32 {
    return 1
}

fn held(f: fn(i32) -> i32) -> i32 {
    return 2
}

fn <T> held_by(f: unsafe fn(T) -> T) -> i32 {
    return 1
}

fn <T> held_by(f: fn(T) -> T) -> i32 {
    return 2
}

fn twice(x: i32) -> i32 {
    return 2 * x
}

@unwind
fn loud(x: i32) -> i32 {
    return x
}

fn main() -> i32 {
    var v: unsafe fn(i32) -> i32 = twice
    var q: @unwind(never) unsafe fn(i32) -> i32 = twice
    var w: fn(i32) -> i32 = twice
    println(
        f"{which(twice)} {which(v)} {which(loud)} {which(fn (x: i32) -> i32 { return x })}",
    )

    println(f"{deduced(twice)} {deduced(loud)} {deduced(v)}")
    println(f"{held(q)} {held(v)} {held(twice)} {held(w)}")
    println(f"{held_by(q)} {held_by(v)} {held_by(w)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 2 1 1 2
// CHECK-NEXT: 1 2 2
// CHECK-NEXT: 1 1 1 2
// CHECK-NEXT: 1 1 2
// RUN: rm -f %t.exe
// RUN: %kairo %s -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=UNWIND
// UNWIND: 1 1 1 1
// UNWIND-NEXT: 2 2 2
// UNWIND-NEXT: 1 1 1 2
// UNWIND-NEXT: 1 1 2
