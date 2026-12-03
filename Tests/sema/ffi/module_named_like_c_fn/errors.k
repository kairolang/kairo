// The module reached through `::` beside a C function of the same name:
// a member the module lacks is the module's miss, and `.` on the name
// still reads the function, which has no members.

ffi "c" import "math.h"

import sqrt

fn f() -> i32 {
    return sqrt::nope()
}

fn g() -> i32 {
    return sqrt.helper()
}

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo errors.k --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: errors.k:10:18: error [R025E]: no member named 'nope' in module 'sqrt'
// CHECK: errors.k:14:12: error [SC100E]: cannot access a member of a function; call it first
// CHECK-NOT: error
