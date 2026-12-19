// A run-time `sizeof [T; n]` evaluates `n`, so an f-string hole that
// reads state after it sees that effect and a hole before it does not,
// whether the f-string makes a string or is borrowed for a const string
// parameter.

import std::io

var calls: i32 = 0

@no_inline
fn len_of(x: usize) -> usize {
    calls += 1
    return x
}

fn main() -> i32 {
    io::println(f"{sizeof [u8; len_of(3)]} {calls}")
    io::println(f"{calls} {sizeof [u16; len_of(2)]} {calls}")
    var s = f"{sizeof [u8; len_of(5)]} {calls}"
    io::println(s)
    io::println(f"{calls} {alignof [i64; len_of(9)]} {calls}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      3 1
// CHECK-NEXT: 1 4 2
// CHECK-NEXT: 5 3
// CHECK-NEXT: 3 8 3
