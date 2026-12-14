// `sizeof` and `alignof` take a type or any expression. A type is tried
// first; an operand that is no type, or one a postfix step continues
// (`s.f`, `p->f`, `a[0]`, `f()`), is a prefix-level expression, so a
// binary operator after it is outside. A bare name stays a type in the
// tree: name resolution decides whether it names a value.

// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s --check-prefix=AST
// RUN: { %kairo %s --print-ast=tree 2>&1 1>/dev/null || true; } | %FileCheck %s --check-prefix=ERR --allow-empty
// ERR-NOT: error [S
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr i32
// AST-NEXT: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-ChainExpr
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-ChainExpr
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-SubscriptExpr
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-CallExpr
// AST: |-ExpressionStmt
// AST-NEXT: | `-BinaryOperatorExpr +
// AST-NEXT: |   |-SizeOfExpr
// AST-NEXT: |   | `-ChainExpr
// AST: |   `-IntegerLiteralExpr 1
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-BinaryOperatorExpr +
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-IntegerLiteralExpr 1
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr
// AST-NEXT: |   `-StringLiteralExpr
// AST: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr s
// AST-NEXT: |-ExpressionStmt
// AST-NEXT: | `-SizeOfExpr s
// AST-NEXT: |-ExpressionStmt
// AST-NEXT: | `-AlignOfExpr
// AST-NEXT: |   `-ChainExpr
// AST: |-ExpressionStmt
// AST-NEXT: | `-AlignOfExpr
// AST-NEXT: |   `-CallExpr
// AST: `-ExpressionStmt
// AST-NEXT:   `-BinaryOperatorExpr *
// AST-NEXT:     |-SizeOfExpr i64
// AST-NEXT:     `-IntegerLiteralExpr 2
sizeof i32
sizeof s.b
sizeof p->a
sizeof arr[0]
sizeof f()
sizeof s.a + 1
sizeof (s.a + 1)
sizeof 1
sizeof "text"
sizeof s
sizeof(s)
alignof s.b
alignof f()
sizeof(i64) * 2
