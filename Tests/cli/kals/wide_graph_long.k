// wide_graph.k at 850 files. The work of a re-check follows the files it
// re-checks and not the size of the project: instructions per re-checked file
// stay within 10% of the 200-file project's (where perf can count them).

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: system-linux, long-tests
// RUN: python3 %S/inputs/wide_graph.py %lsp_dev %kals 850 200 | %FileCheck %s
// CHECK: first check settled: yes
// CHECK-NEXT: leaf edit re-checks at most 3 files: yes
// CHECK-NEXT: core edit re-checks its importers and drains: yes
// CHECK-NEXT: restarts: 0
// CHECK-NEXT: instructions per re-checked file: {{within 10%|not measured}}
