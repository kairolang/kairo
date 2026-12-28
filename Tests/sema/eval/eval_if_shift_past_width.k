// A constant shift count past the width of a typed operand is SC262E in an
// 'eval if' condition, as it is in an 'eval' constant. Untyped operands are
// exact.
eval ONE: i32 = 1
eval S: i32 = 33
eval T: i32 = 32

eval if (ONE << S) == 2 {
    fn which() -> i32 { return 1 }
} else {
    fn which() -> i32 { return 2 }
}

eval if (1 << 40) != 1099511627776 {
    fn wide() -> i32 { return not_exact }
}

fn body() -> i32 {
    eval if (ONE << T) == 1 { return 10 } else { return 20 }
}

fn main() -> i32 { return which() + body() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_shift_past_width.k:8:17: error [SC262E]: shift count 33 is not below the width of 'i32' (32 bits)
// CHECK: eval_if_shift_past_width.k:5:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'S' is declared here
// CHECK: eval_if_shift_past_width.k:19:21: error [SC262E]: shift count 32 is not below the width of 'i32' (32 bits)
// CHECK: eval_if_shift_past_width.k:6:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'T' is declared here
