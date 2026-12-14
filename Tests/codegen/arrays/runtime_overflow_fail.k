// A length whose size in bytes overflows usize stops the program.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: array of 4611686018427387904 elements of 8 bytes does not fit in memory

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var a: [u64; len_of(4611686018427387904)]
    io::println(f"{a.size()}")
    return 0
}
