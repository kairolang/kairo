// A row index past the row count of `[[T; n]; m]` crashes with the fixed
// array's message, on both storage paths.
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: index 4 is out of bounds for length 4

import std::io

@no_inline
fn at(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var a: [[i32; at(3)]; at(4)]
    io::println(f"{a[at(1)][at(2)]}")
    io::println(f"{a[at(4)][0]}")
    return 0
}
