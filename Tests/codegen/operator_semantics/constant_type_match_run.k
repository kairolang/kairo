// A match constant is the value its type holds: 255u8 + 1u8 is 0.

import std::io::println

const ZERO = (255u8 + 1u8) as i32

@no_inline
fn arm(x: i32) -> i32 {
    match x {
        case ZERO { return 1 }
        default { return 0 }
    }
}

fn main() -> i32 {
    println(f"arm {arm(0)} {arm(256)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: arm 1 0
