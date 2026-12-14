// `sizeof a` of a runtime array is its length times its element's size,
// read at run time, for a local and a parameter; `alignof a` is its
// element's. `sizeof s` is no compile-time constant to the extent
// classifier, so `[u8; sizeof s]` is a runtime array.

import std::io

struct P {
    var a: i64 = 0
    var b: i32 = 0
}

fn bytes_of(n: usize, const p: [i32; n]) -> usize {
    return sizeof p
}

fn main() -> i32 {
    var n: usize = 5
    var a: [P; n]
    var s = P()
    var b: [u8; sizeof s]
    var w = [1i32, 2, 3]
    io::println(f"{sizeof a} {alignof a} {sizeof s} {b.size()} {bytes_of(3, w)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 80 8 16 16 12
