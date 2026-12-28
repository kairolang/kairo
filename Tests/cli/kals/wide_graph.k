// A live worker on a project of 120 files where one core file is imported by
// every other. A body edit of a leaf re-checks the leaf and its importer, one
// of the core file re-checks its importers to the end, and the worker is not
// restarted. Driven by inputs/wide_graph.py over Analyzer/Dev/live_bench.py.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: system-linux
// RUN: python3 %S/inputs/wide_graph.py %lsp_dev %kals 120 | %FileCheck %s
// CHECK: first check settled: yes
// CHECK-NEXT: leaf edit re-checks at most 3 files: yes
// CHECK-NEXT: core edit re-checks its importers and drains: yes
// CHECK-NEXT: restarts: 0
