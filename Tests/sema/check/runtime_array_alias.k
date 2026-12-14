// A type alias names one type for every use, so its array length must be a
// compile-time value: a run-time one is SC192E there.
fn alias(n: usize) {
    type Row = [i32; n]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_alias.k:4:22: error [SC192E]: an array length must be a compile-time constant: 'n' is not a constant
