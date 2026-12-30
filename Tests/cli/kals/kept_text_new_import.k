// An import is added to a file that invokes another file's macro. The copy of the
// live worker the text is tried in refuses it, since other imports take a whole
// check, and that is no fault of the text: the worker is to keep it. The entry
// is checked again whole, once, and the next edit reaches its importer. A macro
// call with a wrong number of arguments is a fault of the text: it is held back,
// and typing it costs no whole check. Where a process cannot be copied (Windows)
// the text cannot be tried first: it is kept, and that call and the edit after
// it cost a whole check each. Driven by inputs/kept_text_new_import.py over a
// scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/kept_text_new_import.py %lsp_dev %kals | %FileCheck %if system-windows %{ -DHALF=1 %} %else %{ -DHALF=0 %} %s
// CHECK: import added: whole checks 1, errors in none
// CHECK-NEXT: a parameter more: whole checks 0, errors in main.k
// CHECK-NEXT: and gone again: whole checks 0, errors in none
// CHECK-NEXT: a macro call half typed: whole checks [[HALF]], errors in shared.k
// CHECK-NEXT: and typed: whole checks [[HALF]], errors in none
// CHECK-NEXT: clean shutdown: yes
