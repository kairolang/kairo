// A negative length of a conversion stops the program, as a declaration's
// does: it is no length to compare, so nothing is raised.

import std::io::println

fn f(s: [i32;], n: i32) panic -> usize {
    var a = s as [i32; n]
    return a.size()
}

fn main() -> i32 {
    var v = [1, 2, 3]
    try {
        println(f"{f(v, v[0] - 4)}")
    } catch e: ArraySizeError {
        println("caught")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s --implicit-check-not=caught
// CHECK: array length -3 is negative
