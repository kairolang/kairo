// XFAIL: *
// Waiting on: a list whose element is a fixed array ([[i32; 2]]) does not build; the vector's instance forms a copy and a move of the C array element.
// `x in v` on a vector of fixed arrays compares the arrays element by
// element: the containment form needs the element to be Eq, which an
// array is when its own element is.

import std::io

fn main() {
    var a: [i32; 2]   = [1, 2]
    var b: [i32; 2]   = [2, 1]
    var v: [[i32; 2]] = [[1, 2], [3, 4]]
    io::println(f"in {a in v} {b in v}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK: in true false
