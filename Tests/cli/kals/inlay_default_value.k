// ` = default` after the written type of a variable or field that has no
// initializer and starts with its type's default, with no edit; not where
// the type has no default, on a parameter, or with the setting off.
// Driven by inputs/inlay_default_value.py over a scripted LSP session

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: python3 %S/inputs/inlay_default_value.py %lsp_dev %kals | %FileCheck %s
// CHECK: global 0
// CHECK-NEXT: stat 0
// CHECK-NEXT: per_thread 0.0
// CHECK-NEXT: field_text ""
// CHECK-NEXT: static_field 0
// CHECK-NEXT: local_text ""
// CHECK-NEXT: assigned 0
// CHECK-NEXT: maybe null
// CHECK-NEXT: raw null
// CHECK-NEXT: either -
// CHECK-NEXT: whole -
// CHECK-NEXT: nums -
// CHECK-NEXT: couple -
// CHECK-NEXT: edits: 0
// CHECK-NEXT: setting off: 0
// CHECK-NEXT: other hints with it off: True
// CHECK-NEXT: written out: 13, errors [], hints 0
// CHECK-NEXT: clean shutdown: yes
