// A completion taken back (`$/cancelRequest`) while the live worker has yet to
// answer it is answered "cancelled" at once, and once. A request at another
// place drops it from the worker, where it would be waited for; one for the
// same word uses what it finds. Driven by inputs/completion_cancel.py over a
// scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/completion_cancel.py %lsp_dev %kals | %FileCheck %s
// CHECK: settled: yes
// CHECK-NEXT: cancelled: -32800
// CHECK-NEXT: then another place: ['live'] ['glow']
// CHECK-NEXT: sent: 2 dropped: 1 done: 1
// CHECK-NEXT: cancelled: -32800
// CHECK-NEXT: then the same word: ['memo'] ['loads', 'ticks']
// CHECK-NEXT: cancelled: -32800
// CHECK-NEXT: clean shutdown: yes
