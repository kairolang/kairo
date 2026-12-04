// Completion offers another file's unmarked macro only where the compiler
// expands it: an unmarked top-level macro is `priv` in a file of no module
// (base.k's mdv_hidden!, not offered to its importer use.k) and `prot` in a
// module (mod/m.k's mdv_prot!, offered to mod/sib.k). Both completion paths:
// the compiler's (index off) and the index's. Driven by
// inputs/macro_completion_default_vis.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/macro_completion_default_vis.py %lsp_dev %kals | %FileCheck %s
// CHECK: run use.k macros: ['mdv_pub!']
// CHECK-NEXT: run mod/sib.k macros: ['mdv_prot!']
// CHECK-NEXT: run clean shutdown: yes
// CHECK-NEXT: index settled: yes
// CHECK-NEXT: index use.k macros: ['mdv_pub!']
// CHECK-NEXT: index mod/sib.k macros: ['mdv_prot!']
// CHECK-NEXT: index clean shutdown: yes
