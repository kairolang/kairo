// A closed file that a tool rewrites every second is not checked every second:
// a few runs start at once, and then each waits for a rest after the last. An
// edit in the editor does not wait. Driven by inputs/disk_changes.py over a
// scripted LSP session, with the live check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals rewritten | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals rewritten | %FileCheck %s
// CHECK: rewritten every second for 24 s: checked: yes at most 8 times: yes
// CHECK-NEXT: an edit does not wait: yes
// CHECK-NEXT: clean shutdown: yes
