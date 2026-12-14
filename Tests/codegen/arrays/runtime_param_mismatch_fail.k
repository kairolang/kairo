// A runtime-array parameter checks the argument's length against its
// extent at entry.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: argument has length 3, but parameter 'a' needs length 4

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn sum(n: usize, const a: [i32; n]) -> i32 {
    var s = 0
    for v in a {
        s += v
    }

    return s
}

fn main() -> i32 {
    var w: [i32; len_of(3)]
    io::println(f"{sum(len_of(4), w)}")
    return 0
}
