// An import of the module that declares the methods of an atomic does not lend
// a program the class: it is protected there.

import base::atomics

fn imported(p: *atomics::Atomic<i64, i64>) -> i64 {
    return p->load()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: :6:26: error [SC242E]: 'Atomic' is protected to its module
