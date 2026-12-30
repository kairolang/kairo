// Three entries import a file whose text invokes another file's macro. Two of
// them have a live worker and hold an edited text of it back until a copy has
// checked it; the first is run as a process and reads the text at once. Its
// index is of the buffer's text, whichever answer lands last: a rename and the
// macro's actions are offered after the edit as before it.
// Driven by inputs/rename_after_kept_text.py over a scripted LSP session.
// REQUIRES: system-linux

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/rename_after_kept_text.py %lsp_dev %kals 0 | %FileCheck %s
// RUN: python3 %S/inputs/rename_after_kept_text.py %lsp_dev %kals 8000 | %FileCheck %s
// CHECK: opened: a rename is offered: yes
// CHECK-NEXT: opened: edits: one.k 2, shared.k 1, three.k 2, two.k 2
// CHECK-NEXT: opened: actions at the macro: Expand macro here, View expanded macro
// CHECK-NEXT: typed: a rename is offered: yes
// CHECK-NEXT: typed: edits: one.k 2, shared.k 1, three.k 2, two.k 2
// CHECK-NEXT: typed: actions at the macro: Expand macro here, View expanded macro
// CHECK-NEXT: clean shutdown: yes
