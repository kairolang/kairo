// A value of a primitive completes from the index: its members are the methods
// of the `extend` blocks of the primitive this file sees (`sqrt` of an f64),
// and an integer has none, which is an answer too and not a reason to compile.
// Its limits (`usize::MAX`) are the type's, not the value's. The compiler's own
// list is the same. A call whose overloads return different types is the
// compiler's to type. Driven by inputs/primitive_receiver.py over a scripted
// LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/primitive_receiver.py %lsp_dev %kals | %FileCheck %s
// CHECK: index settled: yes
// CHECK-NEXT:   a call's result: index no sqrt no MAX
// CHECK-NEXT:   a local typed since: index no sqrt no MAX
// CHECK-NEXT:   a literal's local: index no sqrt no MAX
// CHECK-NEXT:   a field: index no sqrt no MAX
// CHECK-NEXT:   a float method's result: index sqrt no MAX
// CHECK-NEXT:   an element: index sqrt no MAX
// CHECK-NEXT:   a float local: index sqrt no MAX
// CHECK-NEXT:   a written float: index sqrt no MAX
// CHECK-NEXT:   overloads that differ: compiler
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: compiler settled: yes
// CHECK-NEXT:   a call's result: compiler no sqrt no MAX
// CHECK-NEXT:   a local typed since: compiler no sqrt no MAX
// CHECK-NEXT:   a literal's local: compiler no sqrt no MAX
// CHECK-NEXT:   a field: compiler no sqrt no MAX
// CHECK-NEXT:   a float method's result: compiler sqrt no MAX
// CHECK-NEXT:   an element: compiler sqrt no MAX
// CHECK-NEXT:   a float local: compiler sqrt no MAX
// CHECK-NEXT:   a written float: compiler sqrt no MAX
// CHECK-NEXT:   overloads that differ: compiler
// CHECK-NEXT: clean shutdown: yes
