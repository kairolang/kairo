// A file that imports more names than one list sends gets its own names, then
// the imported ones the typed letters lead to (as a prefix, or in order and in
// any case), and a list marked `isIncomplete`, so the editor asks again as the
// word grows. Driven by inputs/name_list_cap.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/name_list_cap.py %lsp_dev %kals | %FileCheck %s
// CHECK: settled: yes
// CHECK-NEXT: '': cut at most 500 own: True zeta_last: False
// CHECK-NEXT: 'z': cut at most 500 own: True zeta_last: True
// CHECK-NEXT: 'ZL': cut at most 500 own: True zeta_last: True
// CHECK-NEXT: 'item_69': cut at most 500 own: True zeta_last: {{True|False}} item_69*: 11
// CHECK-NEXT: clean shutdown: yes
