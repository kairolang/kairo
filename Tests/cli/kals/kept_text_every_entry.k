// A text that invokes another file's macro is tried in a copy of the live
// worker and then kept. Two entries whose graphs hold the file each have a
// worker: the first answer decides for the text, and both workers are to keep
// it, so the importers in both graphs are checked against the change. Driven by
// inputs/kept_text_every_entry.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/kept_text_every_entry.py %lsp_dev %kals | %FileCheck %s
// CHECK: one.k checked: yes
// CHECK-NEXT: two.k checked: yes
// CHECK-NEXT: one.k has the error of the change: yes
// CHECK-NEXT: two.k has the error of the change: yes
// CHECK-NEXT: clean shutdown: yes
