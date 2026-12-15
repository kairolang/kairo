// The f8 classes are in the core library (num/Float8.k); std has no rt
// module, so naming them through std::rt is an unresolved import.

import std::rt::Float8::F8E4M3

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s || true; } 2>&1 | %FileCheck %s
// CHECK: float8_std_rt_gone.k:4:13: error [R015E]: 'rt' is not declared in module 'std'
