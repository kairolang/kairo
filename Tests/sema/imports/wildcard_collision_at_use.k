// Two wildcard imports that bring distinct entities under one name are fine
// by themselves: nothing is reported at either import. A use of the name is
// R016E, with one R016N note per candidate. Every non-function kind follows
// the one rule; functions merge into one overload set, so a call is an error
// only when both candidates match at the same rank.

import wa::*
import wb::*

struct Box { var v: i32 }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'I' names more than one non-function symbol
extend Box impl I { fn get(self) -> i32 { return self.v } }

// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'C' names more than one non-function symbol
fn use_class() -> i32 { var c = C(); return 0 }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'S' names more than one non-function symbol
fn use_struct() -> i32 { var s = S { x: 1 }; return 0 }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'E' names more than one non-function symbol
fn use_enum() -> i32 { var e = E::B; return 0 }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'LIMIT' names more than one non-function symbol
fn use_eval() -> i32 { return LIMIT }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'SCALE' names more than one non-function symbol
fn use_const() -> i32 { return SCALE }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'counter' names more than one non-function symbol
fn use_var() -> i32 { return counter }
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [R016E]: ambiguous import: 'T' names more than one non-function symbol
fn use_alias() -> i32 { var t: T = 1; return 0 }

// f(i32) and f(bool) form one overload set: no error.
fn use_overloads() -> i32 { return f(1) + f(true) }
// Both same(i32) match at one rank: the call is ambiguous, the imports are not.
// CHECK-DAG: wildcard_collision_at_use.k:[[@LINE+1]]:{{[0-9]+}}: error [SC064E]: call to 'same' is ambiguous
fn use_same() -> i32 { return same(1) }

// CHECK-DAG: wa.k:2:{{[0-9]+}}: note [R016N]: 'C' could be the class declared here
// CHECK-DAG: wb.k:2:{{[0-9]+}}: note [R016N]: 'C' could be the class declared here
// CHECK-DAG: wa.k:3:{{[0-9]+}}: note [R016N]: 'S' could be the struct declared here
// CHECK-DAG: wb.k:3:{{[0-9]+}}: note [R016N]: 'S' could be the struct declared here
// CHECK-DAG: wa.k:9:{{[0-9]+}}: note [R016N]: 'T' could be the typedef declared here
// CHECK-DAG: wb.k:9:{{[0-9]+}}: note [R016N]: 'T' could be the typedef declared here

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S/inputs/wildcard_collision --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=collision_at_use.k:7: --implicit-check-not=collision_at_use.k:8: --implicit-check-not=SC064E
