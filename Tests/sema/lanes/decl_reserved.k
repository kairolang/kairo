// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --implicit-check-not=SC388W
//
// Every lane vector spelling and every `__builtin_simd_` name is reserved
// as a declared name in every file.

// CHECK: decl_reserved.k:[[@LINE+2]]:6: error [SC017E]: '__builtin_f32x8' is a compiler builtin and cannot be declared
// CHECK: decl_reserved.k:[[@LINE+1]]:6: note [I900N]: every '__builtin_<lane>x<N>' and '__builtin_simd_*' name is reserved
type __builtin_f32x8 = i32

// CHECK: decl_reserved.k:[[@LINE+1]]:4: error [SC017E]: '__builtin_simd_foo' is a compiler builtin and cannot be declared
fn __builtin_simd_foo() { }

// CHECK: decl_reserved.k:[[@LINE+1]]:8: error [SC017E]: '__builtin_i32x3' is a compiler builtin and cannot be declared
struct __builtin_i32x3 { }

// CHECK: decl_reserved.k:[[@LINE+1]]:8: error [SC017E]: '__builtin_m8x16' is a compiler builtin and cannot be declared
fn use(__builtin_m8x16: i32) { }
