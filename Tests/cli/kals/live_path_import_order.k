// A file that names a module by its full path, without an import, is checked
// again after that module. In the other order its tree keeps types of a tree
// that is gone, and a file that uses both finds two types of one name. Driven
// by inputs/live_path_import_order.py
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/live_path_import_order.py %kals %lsp_dev | %FileCheck %s
// CHECK: first check: full; errors: none
// CHECK-NEXT: edit of x.k: refresh; errors: none
// CHECK-NEXT: edit of main.k: refresh; errors: none
// CHECK-NEXT: edit of x.k: refresh; errors: none
// CHECK-NEXT: edit of main.k: refresh; errors: none
