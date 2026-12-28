// A `const` runtime-array parameter whose elements are pointers: the `const` is
// the element's, not that of what it points at, in a Kairo function, in an
// `ffi "c"` one, and where the second passes its array to the first.

import std::io

fn first(n: usize, const a: [unsafe *i32; n]) -> i32 {
    return unsafe *a[0]
}

fn first_const(n: usize, const a: [unsafe *const i32; n]) -> i32 {
    return unsafe *a[0]
}

ffi "c" fn through(n: usize, const a: [unsafe *i32; n], k: i32) -> i32 {
    return first(n, a) * 10 + k
}

ffi "c" fn through_const(n: usize, const a: [unsafe *const i32; n], k: i32) -> i32 {
    return first_const(n, a) * 10 + k
}

fn main() -> i32 {
    var x: i32                    = 4
    var a: [unsafe *i32; 1]       = [unsafe &x]
    var c: [unsafe *const i32; 1] = [unsafe &x]
    io::println(f"kairo {first(1, a)} {first_const(1, c)}")
    io::println(f"c {through(1, a, 7)} {through_const(1, c, 7)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s
// DIAG-NOT:   {{error|warning}}
// CHECK:      kairo 4 4
// CHECK-NEXT: c 47 47
