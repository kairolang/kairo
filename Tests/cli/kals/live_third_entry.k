// A third project entry takes the live worker of the entry used least
// recently, so each of three answers an edit in place after its first check,
// no more than two workers run, and the entry that lost its worker goes on
// answering from what it has until it is edited again. Driven by
// inputs/live_third_entry.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// the live index worker is started by kals_child_spawn, which Windows does not have yet
// XFAIL: host-windows
// RUN: python3 %S/inputs/live_third_entry.py %lsp_dev %kals | %FileCheck %s
// CHECK: a: full, then refresh
// CHECK-NEXT: b: full, then refresh
// CHECK-NEXT: c: full, then refresh
// CHECK-NEXT: workers: 2
// CHECK-NEXT: hover in a, without a worker: yes
// CHECK-NEXT: a: full, then refresh
// CHECK-NEXT: hover in b, without a worker: yes
// CHECK-NEXT: clean shutdown: yes
