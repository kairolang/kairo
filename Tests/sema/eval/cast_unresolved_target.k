// A cast whose target type does not resolve has no canonical type. In an
// array length it is a constant that does not evaluate (SC192E), beside the
// unknown name (R021E); the compiler must not stop on it.
var a: [i32; 3 as Bogus]

const N: i32 = 4 as Bogus
var b: [i32; N]

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: cast_unresolved_target.k:4:14: error [SC192E]: an array length must be a compile-time constant: only a cast to an integer type is evaluated at compile time
// CHECK-DAG: cast_unresolved_target.k:4:19: error [R021E]: unknown type name 'Bogus'
// CHECK-DAG: cast_unresolved_target.k:6:21: error [R021E]: unknown type name 'Bogus'
// CHECK-DAG: cast_unresolved_target.k:7:14: error [SC192E]: an array length must be a compile-time constant: the initializer of 'N' does not evaluate
// CHECK-NOT: unwrap!
