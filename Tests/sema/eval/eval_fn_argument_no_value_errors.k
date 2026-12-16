class <eval N: usize> B {
    fn B(self) { }
}

eval fn div(x: usize) -> usize {
    return 8 / x
}

fn main() -> i32 {
    var a = B<1 / 0>()
    var b = B<div(0)>()
    var c = B<div(4)>()
    return 0
}

// As eval_fn_length_no_value_errors.k, for a generic value argument. A file of
// its own: an error in a length stops the check of the arguments.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :10:{{[0-9]+}}: error [SC192E]: 'N' is a value parameter{{.*}}divides by zero
// CHECK: :11:{{[0-9]+}}: error [SC192E]: 'N' is a value parameter{{.*}}divides by zero
