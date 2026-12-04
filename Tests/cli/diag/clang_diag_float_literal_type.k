// A float literal that underflows to zero at its type is reported with the
// Kairo type the literal has (f16, f32, f64), never the backend's spelling of
// it.

fn main() -> i32 {
    var u: f16 = 1e-10
    var v: f32 = 1e-50
    var w: f64 = 1e-400
    var y: f16 = 1e-6
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s
// CHECK: clang_diag_float_literal_type.k:6:18: warning [C556W]: magnitude of floating-point constant too small for type 'f16'; minimum is
// CHECK: clang_diag_float_literal_type.k:7:18: warning [C556W]: magnitude of floating-point constant too small for type 'f32'; minimum is
// CHECK: clang_diag_float_literal_type.k:8:18: warning [C556W]: magnitude of floating-point constant too small for type 'f64'; minimum is
// CHECK-NOT: clang_diag_float_literal_type.k:9:
// CHECK-NOT: _Float16
// CHECK-NOT: 'float'
// CHECK-NOT: 'double'
