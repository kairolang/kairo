// A live worker that dies four times leaves its entry to a process per run,
// and only until enough time has passed without a death: after it the entry
// has a worker again, and a fifth death counts as the first of a new budget.
// The wait is ten minutes; KALS_DEBUG_RESTART_FORGIVE_MS shortens it.
// Driven by inputs/live_restart_budget.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// the live index worker is started by kals_child_spawn, which Windows does not have yet
// XFAIL: host-windows
// RUN: python3 %S/inputs/live_restart_budget.py %lsp_dev %kals | %FileCheck %s
// CHECK: first: live
// CHECK-NEXT: after death 1: a new worker
// CHECK-NEXT: after death 2: a new worker
// CHECK-NEXT: after death 3: a new worker
// CHECK-NEXT: after death 4: process
// CHECK-NEXT: after the quiet time: live
// CHECK-NEXT: after death 5: live
// CHECK-NEXT: clean shutdown: yes
