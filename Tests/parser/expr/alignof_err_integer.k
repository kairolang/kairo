// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s --check-prefix=AST
// RUN: { %kairo %s --print-ast=tree 2>&1 1>/dev/null || true; } | %FileCheck %s --check-prefix=ERR --allow-empty
// AST: `-ExpressionStmt
// AST-NEXT:   `-BinaryOperatorExpr +
// AST-NEXT:     |-AlignOfExpr
// AST-NEXT:     | `-IntegerLiteralExpr 1
// AST-NEXT:     `-IntegerLiteralExpr 2
// ERR-NOT: error [S
alignof 1 + 2
