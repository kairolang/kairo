// A file an import looked for and did not find is noticed when it is made on
// disk, whatever its editor does meanwhile: its buffer is open and was checked
// on its own before the file was saved, the buffer is closed right after the
// save, or the file was there once and was removed. A save of an open file that
// was read starts no run. Driven by inputs/disk_changes.py over a scripted LSP
// session, with the live check and with a process per run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/disk_changes.py %lsp_dev %kals buffers | %FileCheck %s
// RUN: env KALS_LIVE_CHECK=0 python3 %S/inputs/disk_changes.py %lsp_dev %kals buffers | %FileCheck %s
// CHECK: the file removed: R011E: yes
// CHECK-NEXT: made again under an open buffer, clean: yes
// CHECK-NEXT: an import of no file: R011E: yes
// CHECK-NEXT: made after its buffer was checked, clean: yes
// CHECK-NEXT: another import of no file: R011E: yes
// CHECK-NEXT: made, reported and closed at once, clean: yes
// CHECK-NEXT: an open file saved as it is, runs: 0
// CHECK-NEXT: clean shutdown: yes
