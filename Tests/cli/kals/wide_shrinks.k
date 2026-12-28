// An entry of 100 imports, over WIDE_INDEX_LIMIT, drops to 3. The index of the
// first run after that has the open files' uses alone, so a rename is refused
// until a run over the whole project has followed, and then reaches the files
// that are not open. Driven by inputs/wide_shrinks.py, a process per run.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/wide_shrinks.py %lsp_dev %kals | %FileCheck %s
// CHECK: 100 leaves: refused
// CHECK-NEXT: 3 leaves: 7 edits in 4 files
// CHECK-NEXT: clean shutdown: yes
