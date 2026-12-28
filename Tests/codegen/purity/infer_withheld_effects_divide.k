// A division by zero in a @pure function crashes though nothing reads the
// quotient.
import std::io::println

@pure fn f(x: u8) -> u8 {
    return x / (255u8 + 1u8)
}

fn main() -> i32 {
    var seen = f(7u8)
    println("alive")
    return 0
}

// CHECK-NOT: alive

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/infer
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -fno-infer-purity -o %t.exe --cache-dir %t.d/off
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
