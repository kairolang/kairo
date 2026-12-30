// A `void` call as an argument in a global's initializer: the unit follows the
// call there as it does in a function.

import std::io::println

fn hush() {
    println("hush")
}

fn second(x: void, k: i32) -> i32 {
    return k
}

fn <T> last(k: i32, const x: T) -> i32 {
    return k
}

var a: i32 = second(hush(), 7)
var b: i32 = last(8, hush())

fn main() -> i32 {
    // CHECK: hush
    // CHECK-NEXT: hush
    // CHECK-NEXT: 7 8
    println(f"{a} {b}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
