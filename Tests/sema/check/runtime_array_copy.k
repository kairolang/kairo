// A runtime array is not a value: neither an initializer nor an
// assignment copies one (SC083E), whatever the two lengths are.
@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var n = len_of(3)
    var a: [i32; n]
    var b: [i32; n]
    a = b
    var c = a
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: runtime_array_copy.k:12:9: error [SC083E]: '[i32; runtime]' is not copyable
// CHECK: runtime_array_copy.k:13:13: error [SC083E]: '[i32; runtime]' is not copyable
