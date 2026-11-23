// kals sees the requirements an `eval if` in an interface body keeps, as
// the compiler does: a conformer missing the taken branch's requirement is
// SC162E, one that has it is clean, and the interface's hover lists the
// taken requirement and not the untaken one. Driven by
// inputs/eval_if_interface.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/eval_if_interface.py %lsp_dev %kals | %FileCheck %s
// CHECK: analysed: yes
// CHECK-NEXT: missing: ['SC162E']
// CHECK-NEXT: analysed again: yes
// CHECK-NEXT: fits: []
// CHECK-NEXT: hover: interface Named { | fn id(self) -> i32 | fn name(self) -> i32 | }
// CHECK-NEXT: clean shutdown: yes
