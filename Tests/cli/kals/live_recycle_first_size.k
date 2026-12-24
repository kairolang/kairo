// The size a live worker is measured against is its first check's. A whole
// check inside the worker does not move it, so a worker that such a check
// takes past the limit (175% of the first size plus the slack) is restarted.
// The resident sizes are scripted (KALS_DEBUG_LIVE_RSS_MB): 1000, then 2100
// for the whole check that adding an import makes. Driven by
// inputs/live_recycle_first_size.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// the sizes are read on Linux alone
// REQUIRES: system-linux
// RUN: python3 %S/inputs/live_recycle_first_size.py %lsp_dev %kals | %FileCheck %s
// CHECK: first: full
// CHECK-NEXT: added import: full (an import was added or removed)
// CHECK-NEXT: restarted: yes
// CHECK-NEXT: clean shutdown: yes
