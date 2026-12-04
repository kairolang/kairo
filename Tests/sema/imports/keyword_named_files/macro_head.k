// `static::m!()` names the macro `m!` in a module named static, so the
// preprocessor does not expand the local `m!` after `static ::`. With space
// between (`static ::m!()`) `static` stays the keyword and the local `m!`
// expands.

macro m!() { 100 }

fn h() -> i32 { return static::m!() }

fn k() -> i32 { return static ::m!() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --dump-preprocessed 2>&1 || true; } | %FileCheck %s
// CHECK: fn h ( ) -> i32 { return static
// CHECK-NOT: :: 100
// CHECK: fn k ( ) -> i32 { return static :: 100 }
