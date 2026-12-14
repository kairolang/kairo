// `sizeof [T; n]` with a run-time `n` is `n * sizeof T`, `n` evaluated
// once; `alignof [T; n]` is the element's and evaluates nothing. A length
// whose product overflows crashes with the declaration's message.

import std::io

struct P {
    var a: i64 = 0
    var b: i32 = 0
}

var calls: i32 = 0

@no_inline
fn len_of(x: usize) -> usize {
    calls += 1
    return x
}

fn main() -> i32 {
    var n = len_of(5)
    io::println(f"{sizeof [P; n]} {sizeof [u8; len_of(7)]} {alignof [P; len_of(9)]} calls {calls}")
    var neg: i32 = 0 - 2
    io::println(f"{sizeof [u16; neg + 6]}")
    io::println(f"{sizeof [u64; len_of(usize::MAX / 4)]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK:      80 7 8 calls 2
// CHECK-NEXT: 8
// CHECK-NEXT: array of 4611686018427387903 elements of 8 bytes does not fit in memory
