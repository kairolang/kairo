// A function named by a macro that expands to a primitive type's name: the
// error gives the name the macro made.

macro NAME!() { u8 }

fn NAME!()(x: i32) -> i32 { return x }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: fn_primitive_name_macro.k:6:4: error [S047E]: 'u8' names a primitive type and cannot name a function
