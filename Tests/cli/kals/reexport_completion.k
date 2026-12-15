// Completion after `hub::` offers what hub.k declares and what it
// re-exports: `pub import lib::a::*` (every name of a.k) and `pub import
// lib::b::from_b` (that one name, not other_b). A plain `import lib::c::*`
// is hub.k's own and is not offered. Both completion paths: the compiler's
// (index off) and the index's. Driven by inputs/reexport_completion.py over a
// scripted LSP session. The re-exported names reach completion only: hub.k's
// outline still holds hub_own alone, and go to definition on `hub::from_a`
// still lands on its declaration in lib/a.k.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/reexport_completion.py %lsp_dev %kals | %FileCheck %s
// CHECK: run hub: ['from_a', 'from_b', 'hub_own']
// CHECK-NEXT: run symbols: ['hub_own']
// CHECK-NEXT: run definition: lib/a.k 0
// CHECK-NEXT: run clean shutdown: yes
// CHECK-NEXT: index settled: yes
// CHECK-NEXT: index hub: ['from_a', 'from_b', 'hub_own']
// CHECK-NEXT: index symbols: ['hub_own']
// CHECK-NEXT: index definition: lib/a.k 0
// CHECK-NEXT: index clean shutdown: yes
