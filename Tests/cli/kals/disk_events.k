// The client is asked to report Kairo files and project files. A report about a
// file no entry reads, and another checkout holds hundreds of them, starts no
// run and holds none back, however fast they come: an edit made meanwhile is
// checked. One about a file that has the content it had starts none either, and
// the project file is read again when it changes though nothing reports it.
// Driven by inputs/disk_changes.py over a scripted LSP session, with the live
// check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals events | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals events | %FileCheck %s
// CHECK: asks for Kairo files: yes project files: yes
// CHECK-NEXT: another checkout's project files, runs: 0
// CHECK-NEXT: events for files no entry reads, one in 20 ms, runs: 0
// CHECK-NEXT: an edit made meanwhile is checked: yes
// CHECK-NEXT: events for files no entry reads, one in 100 ms, runs: 0
// CHECK-NEXT: an edit made meanwhile is checked: yes
// CHECK-NEXT: an event for a file that changed, the importer has errors: yes
// CHECK-NEXT: an event for the same content, runs: 0
// CHECK-NEXT: the project file changed with no event, checked again: yes
// CHECK-NEXT: clean shutdown: yes
