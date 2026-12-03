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
// CHECK: clang_diag_float_literal_type.k:6:18: warning [SC001W]: literal '1e-10' rounds to 0.0 at 'f16': it is too small for 'f16'
// CHECK: clang_diag_float_literal_type.k:7:18: warning [SC001W]: literal '1e-50' rounds to 0.0 at 'f32': it is too small for 'f32'
// CHECK: clang_diag_float_literal_type.k:8:18: warning [SC001W]: literal '1e-400' rounds to 0.0 at 'f64': it is too small for 'f64'
// CHECK-NOT: C556W
// CHECK-NOT: clang_diag_float_literal_type.k:9:
// CHECK-NOT: _Float16
// CHECK-NOT: 'float'
// CHECK-NOT: 'double'
