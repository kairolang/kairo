fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The f8 classes and their methods are not in the builtin root's re-exports:
// a program that never names the types does not reach them.
// f8_methods_user.k is the other half.
// RUN: { %kairo %s --type-check-only --print-imports 2>&1 || true; } | %FileCheck %s
// CHECK: -- imports:
// CHECK-NOT: f8_ext
// CHECK-NOT: Float8
