// A library's module.k that is read for its pin alone is no file of the graph
// and has no rows. Open in the editor with its text unchanged, it is no reason
// to check the whole graph again: an edit of another file is re-checked in
// place, as with the module.k closed. An edit of the module.k itself is a whole
// check. Driven by inputs/open_pin_refresh.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/open_pin_refresh.py %lsp_dev %kals | %FileCheck %s
// CHECK: module.k closed: refresh
// CHECK-NEXT: module.k open: refresh
// CHECK-NEXT: and again: refresh
// CHECK-NEXT: the pin edited: full
// CHECK-NEXT: clean shutdown: yes
