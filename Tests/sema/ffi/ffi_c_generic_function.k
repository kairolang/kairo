// C has no templates: an `ffi "c"` function is one C symbol, so it cannot be
// generic, as an `@export` function cannot. Reported at the generic
// parameters.

ffi "c" fn <T> pick(a: T) -> i32

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: ffi_c_generic_function.k:5:13: error [SC369E]: 'ffi "c"' function 'pick' cannot be generic: a C function is one symbol, and a generic function is one per instance
// CHECK-NOT: error
