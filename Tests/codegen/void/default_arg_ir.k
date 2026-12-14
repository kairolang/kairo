// The default of a `void` parameter is a thunk that returns nothing: `()`
// leaves an empty `return`, a `void` call stays the returned call. The call
// that omits it passes the unit after the thunk's call, and the erased twin
// still takes only the non-`void` parameter.

fn bump() { }

fn unit_default(a: void = (), z: i32) -> i32 {
    return z
}

fn call_default(a: void = bump(), z: i32) -> i32 {
    return z
}

fn caller() -> i32 {
    return unit_default(z: 1) + call_default(z: 2)
}

// --- lit wiring ---
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s

// CHECK-DAG: signed int __kairo_erased_unit_default_0(signed int z) noexcept;
// CHECK-DAG: signed int __kairo_erased_call_default_0(signed int z) noexcept;
// CHECK:      void __kairo_default_unit_default_a() {
// CHECK-NEXT:     return;
// CHECK-NEXT: }
// CHECK:      void __kairo_default_call_default_a() {
// CHECK-NEXT:     return::default_arg_ir::bump();
// CHECK-NEXT: }
// CHECK:      signed int caller() noexcept {
// CHECK:          ::default_arg_ir::__kairo_default_unit_default_a();
// CHECK-NEXT:     ::__kairo_unit {
// CHECK:          ::default_arg_ir::__kairo_default_call_default_a();
// CHECK-NEXT:     ::__kairo_unit {
