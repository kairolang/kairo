// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s
// CHECK: `-ExpressionStmt
// CHECK-NEXT:   `-AlignOfExpr
// CHECK-NEXT:     `-CallExpr (1 args)
// CHECK-NEXT:       |-NamedIdentExpr broken
// CHECK-NEXT:       `-IntegerLiteralExpr 45
alignof broken(45)
