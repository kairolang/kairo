// `static::m!()` names the macro `m!` in a module named static. None is
// imported here, so it is an unknown macro like `foo::m!()` and the local `m!`
// does not expand. With space between (`static ::m!()`) `static` stays the
// keyword and the local `m!` expands.

macro m!() { 100 }

fn h() -> i32 { return static::m!() }

fn k() -> i32 { return static ::m!() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --dump-preprocessed 2>&1 || true; } | %FileCheck %s
// CHECK: fn h ( ) -> i32 { return <unknown_macro> }
// CHECK: fn k ( ) -> i32 { return static :: 100 }
// CHECK: macro_head.k:8:24: error [R013E]: unknown macro 'm!'
// CHECK-NOT: error
