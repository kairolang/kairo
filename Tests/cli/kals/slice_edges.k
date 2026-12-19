// kals takes no slice from text that has no body for it: a `/**/` block above a
// declaration is no doc comment, and a document ending in a half-typed generic list
// (`fn <T`, no `>`, no newline) still lists its names for an import completion.
// Driven by inputs/slice_edges.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: python3 %S/inputs/slice_edges.py %lsp_dev %kals | %FileCheck %s
// CHECK: hover under an empty block: answered
// CHECK-NEXT: hover has a doc paragraph: no
// CHECK-NEXT: import completion lists keep: yes
// CHECK-NEXT: clean shutdown: yes
