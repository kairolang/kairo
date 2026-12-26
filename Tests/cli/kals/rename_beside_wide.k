// A project with a small entry and one over the limit for indexing every file,
// whose one open buffer was closed. A file of the wide one changes on disk: a
// rename in the small one is refused until that is checked, since the file may
// use the name, and answers after, though the check brought no new index. Driven
// by inputs/rename_beside_wide.py over a scripted LSP session, with the live
// check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/rename_beside_wide.py %lsp_dev %kals | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/rename_beside_wide.py %lsp_dev %kals | %FileCheck %s
// CHECK: the wide entry's buffer closed: lib.k 1, small.k 2
// CHECK-NEXT: a file of its graph changed: refused
// CHECK-NEXT: and checked: lib.k 1, small.k 2
// CHECK-NEXT: clean shutdown: yes
