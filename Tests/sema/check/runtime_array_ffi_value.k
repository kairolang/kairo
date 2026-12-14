// An `ffi "c"` function with a runtime-array parameter takes the pointer
// alone, so only a direct call, which knows the length, can check it: the
// function is not read as a value. A direct call compiles.
ffi "c" fn takes(n: usize, const a: [i32; n]) -> i32

fn main() -> i32 {
    var g = takes
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_ffi_value.k:7:13: error [SC418E]: 'takes' takes a runtime-sized array with C's ABI, which passes no length; call it directly
// RUN: %kairo --explain SC418E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: an 'ffi "c"' function with a runtime array parameter can only be called
