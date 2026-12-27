// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe
// RUN: %t.exe | %FileCheck %s

// A clause of a library names what it needs in every file that uses it: here
// 'Never', which only the library's '||' mentions. An instance that does not
// conform is one in each file too

import std::io::println
import or_bound_library::{
    Added,
    Kids,
    No,
    Yes,
    padd,
}

fn <T> asks(const s: T) -> i32 { eval if T impl Added { return 1 } else { return 0 } }

fn main() -> i32 {
    // CHECK: 5 5 0
    println(f"{Kids<Yes>().sum()} {padd(Kids<Yes>())} {padd(Kids<No>())}")
    // CHECK-NEXT: 1 0
    println(f"{asks(Kids<Yes>())} {asks(Kids<No>())}")
    return 0
}
