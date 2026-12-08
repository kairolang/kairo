// A null raw function pointer is `&null`, as for any `unsafe *T`: it
// passes as an argument, casts to `unsafe fn(...)` and compares equal.

import std::io::println

fn take(f: unsafe fn(i32)) -> i32 {
    if f == &null { return 1 }
    return 2
}
fn hit(v: i32) {}

fn main() -> i32 {
    var p = &null as unsafe fn(i32)
    var q: unsafe fn(i32) = hit
    println(f"{take(&null)} {take(p)} {take(q)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1 1 2
