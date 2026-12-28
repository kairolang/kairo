// `ffi "c"` on a free function is accepted, and Kairo calls it.

import std::io

ffi "c" fn three() -> i32 { return 3 }

fn main() -> i32 {
    std::io::println(f"{three()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3
