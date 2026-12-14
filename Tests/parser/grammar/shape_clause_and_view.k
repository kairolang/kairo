// `shape { n: e, ... }` between a constructor's parameters and its body
// gives a runtime-shaped class's lengths; entries may wrap, and a trailing
// comma is allowed. `x as view T` reads bytes as T. Both words are
// contextual: `shape` opens a clause only right before `{`, and `view` is a
// cast mode only right before a type name, so `as view` alone casts to a
// type named `view`.
class Buf {
    var n: u32
    var b: [u8; n]
    fn Buf(self, k: u32) shape { n: k * 2 } { }
    fn Buf(self, a: u32, c: u32) shape {
        n: a + c,
    } { }
}

fn f(buf: [const u8;]) {
    var v = buf as view Buf
    var w = buf as view
    var x = buf as view i32
}

// --- lit wiring ---
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: FunctionDecl  Buf(self, k: u32) shape { n: k * 2 }
// CHECK: FunctionDecl  Buf(self, a: u32, c: u32) shape { n: a + c }
// CHECK: VariableDecl var v
// CHECK-NEXT: TypeCastExpr view -> Buf
// CHECK: VariableDecl var w
// CHECK-NEXT: TypeCastExpr -> view
// CHECK: VariableDecl var x
// CHECK-NEXT: TypeCastExpr view -> i32
// CHECK: -- 0 error(s), 0 warning(s) --
