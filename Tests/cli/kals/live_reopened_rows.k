// A library file outside the project's root has index rows while it is open.
// Closed, re-checked with another text and opened again, it has the rows of the
// text it has, not the ones from the time it was open. Driven by
// inputs/live_kept.py.
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/live_kept.py %kals reopened | %FileCheck %s
// CHECK: open: rows
// CHECK-NEXT: closed: no rows
// CHECK-NEXT: open again: rows
// CHECK-NEXT: as a fresh run: yes
