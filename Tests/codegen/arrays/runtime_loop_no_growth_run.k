// A runtime array declared in a loop body is released every iteration: a
// million iterations of a 4 KiB stack array would need 4 GB of stack if the
// loop grew it.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var s: u64 = 0
    for var k: usize = 0; k < 1000000; ++k {
        var a: [u8; len_of(4096)]
        a[k % 4096] = 1
        s += a[k % 4096]
    }

    io::println(f"{s}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1000000
