// An import is added to a file that invokes another file's macro. The copy of the
// live worker the text is tried in refuses it, since other imports take a whole
// check, and that is no fault of the text: the worker is to keep it. The entry
// is checked again, once, and the next edit reaches its importer. Driven by
// inputs/kept_text_new_import.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/kept_text_new_import.py %lsp_dev %kals | %FileCheck %s
// CHECK: import added: settled, main.k has errors: no
// CHECK-NEXT: a parameter more: settled, main.k has errors: yes
// CHECK-NEXT: and gone again: settled, main.k has errors: no
// CHECK-NEXT: clean shutdown: yes
