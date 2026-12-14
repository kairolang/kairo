// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s --check-prefix=AST
// RUN: { %kairo %s --print-ast=tree 2>&1 1>/dev/null || true; } | %FileCheck %s --check-prefix=ERR --allow-empty
// AST: `-ExpressionStmt
// AST-NEXT:   `-SizeOfExpr
// AST-NEXT:     `-StringLiteralExpr "hello there"
// ERR-NOT: error [S
sizeof "hello there"
