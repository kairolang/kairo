// A script's top-level interface is at module scope, beside its statements.

interface Top { fn t(const self) -> i32 }

var x = 1
if x == 1 { x = 2 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: error
