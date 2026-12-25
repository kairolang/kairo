// A predicate that builds a value whose field initializer has an effect is
// called for the elements a search visits and for no other.

import std::io::println
import std::iter::*

var calls = 0
fn seen() -> i32 {
    calls += 1
    return calls
}

struct Mark { var n: i32 = seen() }

fn is_three(p: *const (*const i32)) -> bool {
    var m = Mark {}
    return **p == 3
}

fn main() -> i32 {
    var xs: [i32] = []
    for i in 0..200 {
        xs.push(i)
    }

    var at = iter(xs.iter()).position(is_three) ?? 999
    println(f"at {at} calls {calls}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: at 3 calls 4
