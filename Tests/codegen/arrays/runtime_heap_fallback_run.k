// An array above the cap takes the heap; one below it takes the stack when
// the program's hook reports a limit, the heap when it knows none. Every
// element is built and destroyed exactly once on either path.

import std::io

var built: i64 = 0
var gone: i64 = 0

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

class Cell {
    var v: i64 = 1
    fn Cell(self) {
        built += 1
    }

    fn op finally(self) {
        gone += 1
    }
}

fn sum(n: usize) -> i64 {
    var a: [Cell; n]
    var s: i64 = 0
    for var i: usize = 0; i < a.size(); ++i {
        s += a[i].v
    }

    return s
}

fn main() -> i32 {
    var small = sum(len_of(100))
    var big = sum(len_of(1 << 20))
    io::println(f"{small} {big} built {built} gone {gone}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 100 1048576 built 1048676 gone 1048676
