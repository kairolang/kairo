// A runtime array local: default-initialised, written, read, sized,
// iterated, passed to a const and an @inout runtime-array parameter, and a
// fixed array passed to a runtime-array parameter. Run with a stack hook that
// reports a limit and one that knows none: both paths give the same results.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn total(n: usize, const a: [i64; n]) -> i64 {
    var s: i64 = 0
    for v in a {
        s += v
    }

    return s
}

fn bump(n: usize, @inout a: [i64; n]) {
    for var i: usize = 0; i < a.size(); ++i {
        a[i] += 1
    }
}

fn main() -> i32 {
    var n = len_of(10)
    var a: [i64; n]
    io::println(f"size {a.size()} first {a[0]} last {a[n - 1]}")
    for var i: usize = 0; i < a.size(); ++i {
        a[i] = i as i64 * 3
    }

    io::println(f"total {total(n, a)}")
    bump(n, &a)
    io::println(f"bumped {total(a.size(), a)}")
    var f: [i64; 3] = [4, 5, 6]
    io::println(f"fixed {total(3, f)}")
    const m: i32 = 4
    var b: [u8; len_of(m as usize) * 2]
    io::println(f"b {b.size()}")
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
// CHECK:      size 10 first 0 last 0
// CHECK-NEXT: total 135
// CHECK-NEXT: bumped 145
// CHECK-NEXT: fixed 15
// CHECK-NEXT: b 8
