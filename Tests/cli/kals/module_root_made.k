// A module.k made on disk while a file that imports `module::util` is open
// makes its directory a module root, and deleting it undoes that: the next
// check after each sees it, with the live check (which re-walks the edited
// file in place, in the instance that resolved it before) and with a process
// per run. Driven by inputs/module_root_made.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/module_root_made.py %lsp_dev %kals | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/module_root_made.py %lsp_dev %kals | %FileCheck %s
// CHECK: no module.k: R069E: yes
// CHECK-NEXT: module.k made: main.k clean: yes
// CHECK-NEXT: module.k deleted: R069E: yes
// CHECK-NEXT: clean shutdown: yes
