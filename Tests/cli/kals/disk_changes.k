// A file that changes on disk while no editor has it open is checked again, by
// a client that reports no file changes at all: its importer's diagnostics
// follow, also when the file is removed, made again, or is the one an
// unresolved import names. The same content written again starts no run, and a
// hundred files changed at once start one. Driven by inputs/disk_changes.py over
// a scripted LSP session, with the live check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals changes | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals changes | %FileCheck %s
// CHECK: first check clean: yes
// CHECK-NEXT: a closed file changed, its importer has errors: yes
// CHECK-NEXT: changed back, clean: yes
// CHECK-NEXT: the same content written again, runs: 0
// CHECK-NEXT: the file removed: R011E: yes
// CHECK-NEXT: the file made again, clean: yes
// CHECK-NEXT: an import of no file: R011E: yes
// CHECK-NEXT: its file made, clean: yes
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: 100 files, clean: yes
// CHECK-NEXT: all changed, the importer has errors: yes
// CHECK-NEXT: runs: 1
// CHECK-NEXT: clean shutdown: yes
