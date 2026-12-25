// A rename has no edit at a line a closed file had before it changed on disk:
// from the write on until the file is checked it is refused, also when the
// server has not looked at the disk since and while the run goes, and then its
// edits are at the lines the file has. The same for a buffer that is closed
// with an edit nobody saved. Driven by inputs/disk_changes.py over a scripted
// LSP session, with the live check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals rename | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals rename | %FileCheck %s
// CHECK: as it was read: no edit at an old line: yes renamed in the end: yes
// CHECK-NEXT: a closed file changed: no edit at an old line: yes renamed in the end: yes
// CHECK-NEXT: an open file edited: no edit at an old line: yes renamed in the end: yes
// CHECK-NEXT: closed unsaved: no edit at an old line: yes renamed in the end: yes
// CHECK-NEXT: clean shutdown: yes
