// An import that names no file, in a file that invokes another file's macro: the
// live worker holds the text back, and the error is in no index. The file is
// made on disk and nothing is edited: the error goes. The entry is checked whole
// once for it, since other imports take that, and then nothing runs. A file the
// import does not name starts no run. Where a process cannot be copied (Windows)
// the text cannot be tried first: it is kept, and typing it costs a whole check.
// Driven by inputs/held_import_made.py over a scripted LSP session with the live
// check

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/held_import_made.py %lsp_dev %kals | %FileCheck %if system-windows %{ -DTYPED=1 %} %else %{ -DTYPED=0 %} %s
// CHECK: an import of no file: whole checks [[TYPED]], errors ['R011E']
// CHECK-NEXT: another file made: runs 0
// CHECK-NEXT: its file made: errors [], in main.k []
// CHECK-NEXT: whole checks 1
// CHECK-NEXT: and then: runs 0
// CHECK-NEXT: clean shutdown: yes
