// `shape { n: e, ... }` between a constructor's parameters and its body
// gives a runtime-shaped class's lengths; entries may wrap, and a trailing
// comma is allowed. `shape` is contextual: it opens a clause only right before
// `{`. `view` is an ordinary name, so `as view` casts to a type named `view`.
class Buf {
    var n: u32
    var b: [u8; n]
    fn Buf(self, k: u32) shape { n: k * 2 } { }
    fn Buf(self, a: u32, c: u32) shape {
        n: a + c,
    } { }
}

fn f(buf: [const u8;]) {
    var w = buf as view
}

// --- lit wiring ---
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: FunctionDecl  Buf(self, k: u32) shape { n: k * 2 }
// CHECK: FunctionDecl  Buf(self, a: u32, c: u32) shape { n: a + c }
// CHECK: VariableDecl var w
// CHECK-NEXT: TypeCastExpr -> view
// CHECK: -- 0 error(s), 0 warning(s) --
