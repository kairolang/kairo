// A C pointer to a const array, `const int (*)[2]`, is `unsafe *const [i32; 2]`:
// a result, a parameter and a field of that type are stored, passed on, indexed,
// compared and assigned, and a pointer to a mutable array converts to one.

ffi "c" import "array_record_ffi_const.h"

import std::io

fn <T> same(x: T) -> T {
    return x
}

fn second(p: unsafe *const [i32; 2]) -> i32 {
    return unsafe ((*p)[1])
}

fn main() -> i32 {
    var a: [i32; 2] = [7, 8]
    unsafe {
        var unsafe *p                        = ca_rows()
        var        q: unsafe *const [i32; 2] = ca_rows()
        io::println(
            f"{(*p)[0]} {(*(p + 1))[1]} {p == q} {second(p)} {second(ca_rows())}",
        )

        io::println(
            f"{ca_sum(p)} {ca_sum(ca_rows())} {ca_sum(unsafe &a)} {(*same(p))[1]}",
        )

        q = unsafe &a
        io::println(f"{(*q)[0]} {ca_sum(q)}")

        var unsafe *c = ca_planes()
        io::println(f"{(*c)[1][0]} {(*(c + 1))[0][1]}")

        var        h  = ca_held()
        var unsafe *r = h.row
        h.row = p
        io::println(f"{(*r)[1]} {(*h.row)[1]} {h.row == p}")

        var f = ca_sum
        var g = ca_rows
        io::println(f"{f(p)} {f(unsafe &a)} {(*g())[0]}")
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/array_record_ffi_const.c -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      1 4 true 2 2
// CHECK-NEXT: 3 3 15 2
// CHECK-NEXT: 7 15
// CHECK-NEXT: 3 6
// CHECK-NEXT: 6 2 true
// CHECK-NEXT: 3 15 1
