fn main() -> i32 {
    var x: f8e4m3 = 1.0
    return if (x.is_nan()) => 1 else => 0
}

// --- lit wiring -----------------------------------------------------------
// A file that names f8e4m3 or f8e5m2 loads num/Float8.k, and with it the
// methods of the two types (num/f8_ext.k). f8_methods_lazy.k is the other half.
// RUN: { %kairo %s --type-check-only --print-imports 2>&1 || true; } | %FileCheck %s
// CHECK: -- imports:
// CHECK: num::f8_ext
// CHECK-NOT: error [
// RUN: %kairo %s --type-check-only
