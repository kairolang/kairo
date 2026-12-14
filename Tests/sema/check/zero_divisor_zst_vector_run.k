// A vector and the slice iterators at a zero-sized element type build and
// run: the library leaves its divisions by `sizeof T` out for such a type,
// so none of them is a division by zero for that instance.

import std::io
import std::iter::*

struct E { }

fn main() -> i32 {
    var v: [E] = []
    v.push(E())
    v.push(E())
    v.push(E())
    var n: usize = 0
    for e in v {
        n += 1
    }

    var back      = iter(v.iter()).rev().count()
    var lastp     = iter(v.iter()).last()
    var has:  i32 = if lastp == null => 0 else => 1
    std::io::println(f"{v.size()} {n} {back} {has}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3 3 3 1
