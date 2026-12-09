// RUN: { %kairo %s --type-check-only --cmax-errors=0 --error-format=basic 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A reserved lane type or `__builtin_simd_` spelling is its own code, not
// the reserved-prefix one, and `--explain` has text for it.

// CHECK: reserved_name_code.k:[[@LINE+1]]:8: error [SC402E]: '__builtin_f32x4' is a compiler builtin and cannot be declared
struct __builtin_f32x4 { var x: i32 }
