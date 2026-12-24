// A value that replaces the container of its place by a shorter one: the
// element the place names is not there when the value is stored, so the store
// is an index out of bounds and stops the program. It is not written to the
// storage the container had.

import std::io::println

fn replace(v: *[i32], n: i32) -> i32 {
    *v = [n, n]
    return n
}

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    v[0] = replace(&v, 5) + 1
    println(f"kept {v[0]} {v[1]}")
    v    = [1, 2, 3]
    v[2] = replace(&v, 5)
    println(f"stored past the end, size {v.size()}")
    return 0
}

// --- lit wiring --------------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/o0
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: not --crash %t.o2.exe 2>&1 | %FileCheck %s --check-prefix=OUT --match-full-lines
//
// OUT: kept 6 5
// OUT-NEXT: index 2 is out of bounds for length 2
