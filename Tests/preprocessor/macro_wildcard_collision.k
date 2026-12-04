// Two wildcard imports that each bring a macro m!: the imports alone are
// fine, a use of m! is R016E with one R016N note per macro, and a named
// import of one of them (macro_wildcard_collision_named.k) settles it. One
// macro reached along two paths (wc.k re-exports wa.k) is one macro.

import wa::*
import wb::*
import wc::*

// CHECK: macro_wildcard_collision.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: macro 'm!' is brought by more than one wildcard import
fn main() -> i32 { return m! }
// CHECK-NEXT: wa.k:13:{{[0-9]+}}: note [R016N]: 'm!' could be the macro declared here
// CHECK-NEXT: wb.k:13:{{[0-9]+}}: note [R016N]: 'm!' could be the macro declared here

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/../sema/imports/inputs/wildcard_collision --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: { %kairo %S/inputs/macro_wildcard_collision_unused.k -I %S/../sema/imports/inputs/wildcard_collision --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --check-prefix=QUIET
// QUIET-NOT: error
