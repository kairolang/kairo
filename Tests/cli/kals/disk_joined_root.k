// A project may spell a search root as one word, -Ilib. A file made there that an
// unresolved import names is seen as in any other root, by a client that
// reports no file changes. Driven by inputs/disk_changes.py over a scripted LSP
// session, with the live check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals joined | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals joined | %FileCheck %s
// CHECK: an import of no file: R011E: yes
// CHECK-NEXT: its file made, clean: yes
// CHECK-NEXT: clean shutdown: yes
