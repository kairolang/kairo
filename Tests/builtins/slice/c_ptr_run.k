// c_ptr reads the contents and c_ptr_mutable writes them, on a slice, a
// vector, a fixed array and a string. A write through c_ptr_mutable is seen
// through the container it points into.

import std::io

fn main() -> i32 {
    var v:  [i32] = [1, 2, 3]
    var *w?       = v.c_ptr_mutable()
    if w? {
        *w = 10
    }

    var *r? = v.c_ptr()
    io::println(f"vector: {v[0]} {if r? => *r else => -1}")
    var s    = v[1..]
    var *sw? = s.c_ptr_mutable()
    if sw? {
        *sw = 20
    }

    var *sr? = s.c_ptr()
    io::println(f"slice: {v[1]} {if sr? => *sr else => -1}")
    var a:   [i32; 3] = [4, 5, 6]
    var *aw?          = a.c_ptr_mutable()
    if aw? {
        *aw = 40
    }

    var *ar? = a.c_ptr()
    io::println(f"array: {a[0]} {if ar? => *ar else => -1}")
    var t  = "kairo"
    var *p = t.c_ptr()
    io::println(f"string: {*p == 107} {p == t.data()}")
    return 0
}

// CHECK: vector: 10 10
// CHECK-NEXT: slice: 20 20
// CHECK-NEXT: array: 40 40
// CHECK-NEXT: string: true true

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
