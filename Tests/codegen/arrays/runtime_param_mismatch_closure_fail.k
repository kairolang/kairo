// A closure's runtime-array parameter is checked at entry as a function's
// is, through the `fn` value that holds it.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK-NOT: got
// CHECK: argument has length 3, but parameter 'a' needs length 4

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var w: [i64; len_of(3)]
    var f = fn (n: usize, @inout a: [i64; n]) -> i64 {
        return a[0]
    }

    io::eprintln(f"got {f(len_of(4), &w)}")
    return 0
}
