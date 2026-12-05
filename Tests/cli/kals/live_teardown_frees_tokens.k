// The live index worker makes a new compiler instance for a whole check and
// destroys the old one. Destroying it frees every file's tokens and
// identifier table, those of an import cycle's files included, and the
// argument buffers of every macro use. Driven by
// inputs/live_teardown_frees_tokens.py, which edits a graph that never
// reaches Sema six times and reads the worker's heap census.
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/live_teardown_frees_tokens.py %kals | %FileCheck %s
// CHECK: every edit a whole check: yes
// CHECK-NEXT: destroyed instances seen: yes
// CHECK-NEXT: token buffers freed with their instance: yes
