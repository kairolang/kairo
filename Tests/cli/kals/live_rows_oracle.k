// What the live index worker keeps for a file is what a new run would write
// for it. A generated project of 30 files is checked and kept. A file that
// only the entry imports is edited, then one that every other file imports,
// and the queue of its importers is drained. After each edit every file node
// of the worker's snapshot is compared with the one a fresh `kals --worker`
// writes for the same texts. Driven by inputs/live_rows_oracle.py.
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/live_rows_oracle.py %kals %lsp_dev | %FileCheck %s
// CHECK: first check: full, drained
// CHECK-NEXT: leaf edit: refresh, drained
// CHECK-NEXT: at most 3 files re-checked: yes
// CHECK-NEXT: the leaf's node changed: yes
// CHECK-NEXT: file nodes compared: 30
// CHECK-NEXT: the edit changed other files' nodes: yes
// CHECK-NEXT: conditional blocks listed: yes
// CHECK-NEXT: file nodes that differ: none
// CHECK-NEXT: core edit: refresh, drained
// CHECK-NEXT: more than half of the project re-checked: yes
// CHECK-NEXT: file nodes compared: 30
// CHECK-NEXT: the edit changed other files' nodes: yes
// CHECK-NEXT: conditional blocks listed: yes
// CHECK-NEXT: file nodes that differ: none
