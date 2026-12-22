// A graph over WIDE_INDEX_LIMIT has index rows for the open buffers only, so
// a rename of a name another file can use is refused rather than applied to
// part of the project. A name no other file can use still renames. Driven by
// inputs/wide_rename.py, with a process per run and with a live worker; one
// entry of the two is over the limit when there are 100 leaves. It is refused
// too while an entry that could use the name has no index, naming the entry;
// opening that file is enough.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/wide_rename.py %lsp_dev %kals | %FileCheck %s
// CHECK: runs, 3 leaves
// CHECK-NEXT:   public function: prepare True, 9 edits in 5 files
// CHECK-NEXT:   local: prepare True, 2 edits in 1 files
// CHECK-NEXT:   private function: prepare True, 2 edits in 1 files
// CHECK-NEXT:   its parameter: prepare True, 2 edits in 1 files
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: runs, 100 leaves
// CHECK-NEXT:   public function: prepare refused (cannot rename: the project is too large for kals to know every use, so nothing was changed), rename refused (cannot rename: the project is too large for kals to know every use, so nothing was changed)
// CHECK-NEXT:   local: prepare True, 2 edits in 1 files
// CHECK-NEXT:   private function: prepare True, 2 edits in 1 files
// CHECK-NEXT:   its parameter: prepare True, 2 edits in 1 files
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: runs, two entries
// CHECK-NEXT:   public function: prepare refused (cannot rename: two.k has not been checked yet and may use the name, so nothing was changed; open it and try again), rename refused (cannot rename: two.k has not been checked yet and may use the name, so nothing was changed; open it and try again)
// CHECK-NEXT:   local: prepare True, 2 edits in 1 files
// CHECK-NEXT:   two.k opened: prepare True, 5 edits in 3 files
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: live, 3 leaves
// CHECK-NEXT:   public function: prepare True, 9 edits in 5 files
// CHECK-NEXT:   local: prepare True, 2 edits in 1 files
// CHECK-NEXT:   private function: prepare True, 2 edits in 1 files
// CHECK-NEXT:   its parameter: prepare True, 2 edits in 1 files
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: live, 100 leaves
// CHECK-NEXT:   public function: prepare refused (cannot rename: the project is too large for kals to know every use, so nothing was changed), rename refused (cannot rename: the project is too large for kals to know every use, so nothing was changed)
// CHECK-NEXT:   local: prepare True, 2 edits in 1 files
// CHECK-NEXT:   private function: prepare True, 2 edits in 1 files
// CHECK-NEXT:   its parameter: prepare True, 2 edits in 1 files
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: live, two entries
// CHECK-NEXT:   public function: prepare refused (cannot rename: two.k has not been checked yet and may use the name, so nothing was changed; open it and try again), rename refused (cannot rename: two.k has not been checked yet and may use the name, so nothing was changed; open it and try again)
// CHECK-NEXT:   local: prepare True, 2 edits in 1 files
// CHECK-NEXT:   two.k opened: prepare True, 5 edits in 3 files
// CHECK-NEXT: clean shutdown: yes
