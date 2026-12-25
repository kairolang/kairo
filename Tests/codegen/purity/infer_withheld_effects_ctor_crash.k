// A crash in the constructor a declaration runs happens though nothing reads the
// value.
import std::io::println

struct R {
    var v: i32
    fn R(self) {
        crash!("stop")
    }
}

fn f() -> i32 {
    var r: R
    return 1
}

fn main() -> i32 {
    var seen = f()
    println("alive")
    return 0
}

// CHECK-NOT: alive

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -O2 -finfer-purity -o %t.exe --cache-dir %t.d/infer
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -fno-infer-purity -o %t.exe --cache-dir %t.d/off
// RUN: { %t.exe 2>&1 || true; } | %FileCheck %s
