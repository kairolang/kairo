// A call `Type::m(obj, ...)` writes its object as the first argument: the hint and
// the `&` mark of each later argument are its own parameter's, in a call that
// expands a pack too.
// Driven by inputs/object_argument.py over a scripted LSP session.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: python3 %S/inputs/object_argument.py %lsp_dev %kals | %FileCheck %s
// CHECK: dot width:3 height:4
// CHECK-NEXT: named width:5 height:6
// CHECK-NEXT: pack to:&
// CHECK-NEXT: mapped & mutates pointer
// CHECK-NEXT: expanded & mutates pointer
// CHECK-NEXT: clean shutdown: yes
