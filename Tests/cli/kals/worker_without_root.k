// A worker started without --root indexes the open buffers alone, so its
// snapshot does not say that every file of the graph is indexed, however few
// there are. Driven by inputs/live_kept.py.
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/live_kept.py %kals rootless | %FileCheck %s
// CHECK: no root, run: 1 files, every file indexed: no
// CHECK-NEXT: no root, live: 1 files, every file indexed: no
// CHECK-NEXT: a root, run: 2 files, every file indexed: yes
// CHECK-NEXT: a root, live: 2 files, every file indexed: yes
