// An index past a runtime array's length crashes with the fixed array's
// message, on both storage paths.
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: index 5 is out of bounds for length 5

import std::io

@no_inline
fn at(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var a: [i32; at(5)]
    io::println(f"{a[at(5)]}")
    return 0
}
