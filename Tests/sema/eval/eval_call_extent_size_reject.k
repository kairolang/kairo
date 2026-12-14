// A fixed array whose length is an eval call has its slice view's `size()`,
// but Sema does not know that length as a number: the call is no
// compile-time constant. An array length that names it makes a runtime array
// of that many elements: the view's run-time call, never a fold to 0.

import std::io

eval fn three() -> usize {
    return 3
}

fn main() -> i32 {
    var a: [i32; three()] = [1, 2, 3]
    var b: [u8; a.size()]
    io::println(f"{b.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3
