// An `ffi "c++"` function takes a runtime array as a Kairo function does, with
// its length: it is read as a value, a call through the value is checked, and
// an overload that takes a pointer is a different function.

import std::io

ffi "c++" fn last(n: usize, const a: [i32; n]) -> i32 {
    return a[n - 1]
}

ffi "c++" fn which(n: usize, const a: [i32; n]) -> i32 {
    return 1
}

ffi "c++" fn which(n: usize, a: unsafe *const i32) -> i32 {
    return 2
}

fn main() -> i32 {
    var a = [1, 2, 3]
    var f = last
    io::println(f"value {f(3, a)}")
    io::println(f"overload {which(3, a)} {which(3, unsafe &a[0])}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      value 3
// CHECK-NEXT: overload 1 2
