// A closed file that changed on disk and is opened before the server looked is
// checked: its buffer equals the disk, but the index is of the text before, and
// its importer's errors are of that one too. One run is enough for it. A file
// opened with the text the last run read starts none. Driven by
// inputs/disk_changes.py over a scripted LSP session, with the live check and
// with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals opened | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals opened | %FileCheck %s
// CHECK: opened as it was read, runs: 0
// CHECK-NEXT: changed on disk and opened at once, its importer has errors: yes
// CHECK-NEXT: runs: 1
// CHECK-NEXT: clean shutdown: yes
