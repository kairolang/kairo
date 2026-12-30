// A graph that shrinks back under the limit for indexing the whole project is
// run twice: the first run indexes the open files alone, the second every file.
// A rename asked for between the two is refused, since the uses in u.k, which
// is not open, are not in the index: the edits would leave them with the old
// name. Driven by inputs/rename_after_shrink.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/rename_after_shrink.py %lsp_dev %kals | %FileCheck %s
// CHECK: under the limit:
// CHECK-NEXT:   prepare: True
// CHECK-NEXT:   rename: lib.k 1, main.k 2, u.k 2
// CHECK-NEXT: over it:
// CHECK-NEXT:   prepare: refused (cannot rename: the project is too large for kals to know every use, so nothing was changed)
// CHECK-NEXT:   rename: refused (cannot rename: the project is too large for kals to know every use, so nothing was changed)
// CHECK-NEXT: back under it, after run 1:
// CHECK-NEXT:   prepare: refused (cannot rename: the project is too large for kals to know every use, so nothing was changed)
// CHECK-NEXT:   rename: refused (cannot rename: the project is too large for kals to know every use, so nothing was changed)
// CHECK-NEXT: runs in all: 2
// CHECK-NEXT: after the last:
// CHECK-NEXT:   prepare: True
// CHECK-NEXT:   rename: lib.k 1, main.k 2, u.k 2
// CHECK-NEXT: clean shutdown: yes
