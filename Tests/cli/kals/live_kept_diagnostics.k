// A file that still has errors after an edit of it: the live index worker's
// snapshot lists them as a fresh run does, and is a JSON document. Driven by
// inputs/live_kept.py.
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/live_kept.py %kals diagnostics | %FileCheck %s
// CHECK: first check: full 2 errors
// CHECK-NEXT: edit: refresh 2 errors
// CHECK-NEXT: as a fresh run: yes
