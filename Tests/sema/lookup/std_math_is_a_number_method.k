// A math function looked for in `std` is a method of the number.

fn main() -> i32 {
    var x: f64 = 2.0
    var y = std::sqrt(x)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: std_math_is_a_number_method.k:5:18: error [R025E]: no member named 'sqrt' in module 'std'
// CHECK: std_math_is_a_number_method.k:5:18: note [I900N]: 'sqrt' is a method of a number: call it on the value, as 'x.sqrt(...)'
