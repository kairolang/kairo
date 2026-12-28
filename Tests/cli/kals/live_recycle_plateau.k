// A live worker is restarted at a pause only when it has grown past the size
// its wide drains leave it at, not for having grown past its first check's.
// The resident sizes are scripted (KALS_DEBUG_LIVE_RSS_MB): 1000 for the
// first check, 1450 after each of three edits of a file that forty import,
// then 1800, within 15% of the first size and the slack of those, and 1900,
// past it. Driven by inputs/live_recycle_plateau.py over a scripted LSP
// session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// the sizes are read on Linux alone
// REQUIRES: system-linux
// RUN: python3 %S/inputs/live_recycle_plateau.py %lsp_dev %kals | %FileCheck %s
// CHECK: first: full
// CHECK-NEXT: drain 1: refresh, 42 files
// CHECK-NEXT: drain 2: refresh, 42 files
// CHECK-NEXT: drain 3: refresh, 42 files
// CHECK-NEXT: drain 4: refresh, 42 files
// CHECK-NEXT: pause at 1800: kept
// CHECK-NEXT: drain 5: refresh, 42 files
// CHECK-NEXT: pause at 1900: restarted
// CHECK-NEXT: clean shutdown: yes
