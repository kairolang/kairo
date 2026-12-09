// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
//
// A lane index that is not a constant is bounds-checked like every other
// index, with the standard message.

import std::io

fn pick(v: __builtin_i32x4, i: usize) -> i32 {
    return v[i]
}

fn main() -> i32 {
    var v: __builtin_i32x4 = [10, 20, 30, 40]
    // CHECK: 40
    io::println(f"{pick(v, 3)}")
    // CHECK: index 5 is out of bounds for length 4
    io::println(f"{pick(v, 5)}")
    return 0
}
