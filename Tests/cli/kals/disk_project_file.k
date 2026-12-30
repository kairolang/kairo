// A project file that a tool rewrites faster than a check lasts does not stop
// every check: a few start over with the new command line, and then one runs to
// its end before the next. The text it has in the end is the one that counts.
// Driven by inputs/disk_changes.py over a scripted LSP session, with the live
// check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals project | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals project | %FileCheck %s
// CHECK: the import is in no root: R011E: yes
// CHECK-NEXT: the project file rewritten every second, a run ends: yes
// CHECK-NEXT: its last text is the one checked, clean: yes
// CHECK-NEXT: clean shutdown: yes
