// Two run-time lengths of one spelling are two numbers when a write runs
// between them: the array is tested against the length its new type has, and
// no element is copied past the shorter one.

import std::io::println

fn through_pointer(p: *usize) panic -> i32 {
    var a: [i32; *p] = [1; *p]
    *p = 5
    var b: [i32; *p] = a as [i32; *p]
    return b[4]
}

fn through_element(s: [usize;]) panic -> i32 {
    var a: [i32; s[0]] = [1; s[0]]
    s[0] = 6
    var b: [i32; s[0]] = a as [i32; s[0]]
    return b[5]
}

fn through_name(first: usize) panic -> i32 {
    var n           = first
    var a: [i32; n] = [1; n]
    n = 7
    var b: [i32; n] = a as [i32; n]
    return b[6]
}

fn unchanged(p: *usize) panic -> i32 {
    var a: [i32; *p] = [4; *p]
    var b: [i32; *p] = a as [i32; *p]
    return b[1]
}

fn main() -> i32 {
    var n: usize = 2
    try {
        println(f"{unchanged(&n)}")
        println(f"{through_pointer(&n)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    var v: [usize] = [2]
    try {
        println(f"{through_element(v)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    try {
        println(f"{through_name(2)}")
    } catch e: ArraySizeError {
        println(f"{e.have} {e.need}")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      4
// CHECK-NEXT: 2 5
// CHECK-NEXT: 2 6
// CHECK-NEXT: 2 7
