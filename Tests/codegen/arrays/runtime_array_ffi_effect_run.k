// The length check of an `ffi "c"` call reads the extent after every argument
// that can change it, as the function itself would: a global the extent reads,
// an `inout` argument written by a later one, and a pointer's target. The
// arguments are evaluated once, in the order written.

import std::io

var size: usize = 2

@no_inline
fn resize(n: usize) -> i32 {
    io::println(f"resize {n}")
    size = n
    return 7
}

@no_inline
fn set(@inout n: usize, to: usize) -> i32 {
    io::println(f"set {to}")
    n = to
    return 7
}

@no_inline
fn say(n: i32) -> i32 {
    io::println(f"say {n}")
    return n
}

ffi "c" fn of_global(const a: [i32; size], j: i32, k: i32) -> i32 {
    return a.size() as i32 * 100 + j * 10 + k
}

ffi "c" fn of_inout(@inout n: usize, const a: [i32; n], k: i32) -> i32 {
    return a[3] * 10 + k
}

ffi "c" fn of_target(n: *usize, const a: [i32; *n], k: i32) -> i32 {
    return a[3] * 10 + k
}

fn main() -> i32 {
    var a = [1, 2, 3, 4]
    io::println(f"global {of_global(a, resize(4), say(3))}")
    var n: usize = 2
    io::println(f"inout {of_inout(&n, a, set(&n, 4))}")
    n = 2
    io::println(f"target {of_target(&n, a, set(&n, 4))}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      resize 4
// CHECK-NEXT: say 3
// CHECK-NEXT: global 473
// CHECK-NEXT: set 4
// CHECK-NEXT: inout 47
// CHECK-NEXT: set 4
// CHECK-NEXT: target 47
