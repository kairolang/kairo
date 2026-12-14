// A negative run-time extent stops the program before any storage is taken.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: array length -3 is negative

import std::io

@no_inline
fn len_of(x: i32) -> i32 {
    return x
}

fn main() -> i32 {
    var a: [u8; len_of(-3)]
    io::println(f"{a.size()}")
    return 0
}
