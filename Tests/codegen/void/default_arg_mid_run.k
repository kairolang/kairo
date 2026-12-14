// A `void` parameter with a default between two defaulted parameters, and
// one alone, called from Kairo with every argument left out, some and all
// given, at -O0 and -O2.

// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 -o %t.d/o0.exe --cache-dir %t.d/c0
// RUN: %t.d/o0.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.d/o2.exe --cache-dir %t.d/c2
// RUN: %t.d/o2.exe | %FileCheck %s --match-full-lines

import std::io::*

fn f(a: void = ()) -> i32 {
    return 7
}

fn g(x: i32 = 1, a: void = (), y: i32 = 2) -> i32 {
    return x * 10 + y
}

fn main() -> i32 {
    println(f"{f()} {f(())} {g()} {g(3)} {g(3, ())} {g(3, (), 4)}")
    // CHECK: 7 7 12 32 32 34
    return 0
}
