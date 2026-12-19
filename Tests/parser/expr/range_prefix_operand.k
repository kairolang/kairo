// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s --check-prefix=AST
// A prefix range takes its bound at the precedence of the infix range's right operand:
// `..j - 1` is `..(j - 1)`, and a comparison after it is part of the bound (range binds looser).
// AST: NamedIdentExpr a
// AST-NEXT: RangeExpr ..
// AST-NEXT: BinaryOperatorExpr -
// AST-NEXT: NamedIdentExpr j
// AST-NEXT: IntegerLiteralExpr 1
// AST: NamedIdentExpr b
// AST-NEXT: RangeExpr ..=
// AST-NEXT: BinaryOperatorExpr +
// AST-NEXT: BinaryOperatorExpr *
// AST-NEXT: NamedIdentExpr j
// AST-NEXT: IntegerLiteralExpr 2
// AST-NEXT: IntegerLiteralExpr 1
// AST: NamedIdentExpr c
// AST-NEXT: RangeExpr ..
// AST-NEXT: BinaryOperatorExpr -
// AST-NEXT: CallExpr (1 args)
// AST: NamedIdentExpr d
// AST-NEXT: RangeExpr ..
// AST-NEXT: BinaryOperatorExpr ==
// AST-NEXT: NamedIdentExpr j
// AST-NEXT: NamedIdentExpr x
a = ..j - 1
b = ..=j * 2 + 1
c = ..f(j) - 1
d = ..j == x
