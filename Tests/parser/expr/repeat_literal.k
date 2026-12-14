// `[x; n]` is a repeat literal: one list node holding the element and the
// count, never n nodes. A list with more than one element is unchanged, and
// the element may itself be a repeat literal.
var a = [0; 64]
var b = [1, 2, 3]
var c = [[0; 2]; 3]

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: VariableDecl var a
// CHECK-NEXT: `-ListLiteralExpr (1) [repeat]
// CHECK-NEXT: |-IntegerLiteralExpr 0
// CHECK-NEXT: `-IntegerLiteralExpr 64
// CHECK: VariableDecl var b
// CHECK-NEXT: `-ListLiteralExpr (3)
// CHECK-NOT: [repeat]
// CHECK: VariableDecl var c
// CHECK-NEXT: `-ListLiteralExpr (1) [repeat]
// CHECK-NEXT: |-ListLiteralExpr (1) [repeat]
// CHECK-NEXT: | |-IntegerLiteralExpr 0
// CHECK-NEXT: | `-IntegerLiteralExpr 2
// CHECK-NEXT: `-IntegerLiteralExpr 3
