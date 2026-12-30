// A file that changes on disk after a project's first run read it, and is opened
// before that run ends: the run was not given the buffer, and its buffer equals
// the disk by the time it ends, but not the text that was read. The entry runs
// again with the buffer, and then nothing runs. Driven by inputs/disk_changes.py
// over a scripted LSP session, with the live check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals first | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals first | %FileCheck %s
// CHECK: the first run was going: yes
// CHECK-NEXT: changed and opened during it, the importer has errors: yes
// CHECK-NEXT: and then, runs: 0
// CHECK-NEXT: clean shutdown: yes
