// A tuple literal suppresses newlines only between its parentheses. After
// its `)` a newline ends the statement again, so a following line that
// starts with an operator that can also be a prefix (`*`, `-`, `&`, ...)
// is a statement of its own, not the right operand of a binary operator
// whose left operand is the tuple, and a line that starts with `(` is not a
// call on the line above. This holds for every later line of the block, not
// only the next one.
//
// The other direction: an operator that can only be infix (`==`) at the
// start of the next line still continues the expression.

fn deref_after_tuple(p: i32) -> i32 {
    var q: i32 = 0
    var unsafe *r = unsafe &q
    var t = (p, p)
    *r = 3
    return q + t.1
}

fn later_lines(y: i32) -> i32 {
    var t = (y, y)
    var z = t.0
    -z
    return z
}

fn paren_line(y: i32) -> i32 {
    var t = (y, y)
    var z = t.1
    (z)
    return z
}

fn infix_continues(y: i32) -> bool {
    var t = (y, y)
    return t.0
        == t.1
}

fn main() -> i32 {
    if deref_after_tuple(4) != 7 {
        return 1
    }
    if later_lines(5) != 5 {
        return 2
    }
    if !infix_continues(6) {
        return 3
    }
    if paren_line(8) != 8 {
        return 4
    }
    return 0
}

// --- lit wiring ---

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// BEGIN-GENERATED-CHECKS(AST) mode=ast -- regenerate with Tests/gen_checks.py, do not hand-edit
// RUN: { %kairo %s --type-check-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=AST
// AST: ============== AST (tree) for fid 0 ==============
// AST-NEXT: TranslationUnit '{{.*}}'(fid=0)
// AST-NEXT: |-FunctionDecl  deref_after_tuple(p: i32) -> i32
// AST-NEXT: | |-ParamDecl p: i32
// AST-NEXT: | `-CompoundStmt (5)
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var q: i32
// AST-NEXT: |   |   `-IntegerLiteralExpr 0
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var unsafe *r
// AST-NEXT: |   |   `-UnsafeExpr
// AST-NEXT: |   |     `-UnaryOperatorExpr prefix &
// AST-NEXT: |   |       `-NamedIdentExpr q
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var t
// AST-NEXT: |   |   `-TupleLiteralExpr (2)
// AST-NEXT: |   |     |-NamedIdentExpr p
// AST-NEXT: |   |     `-NamedIdentExpr p
// AST-NEXT: |   |-ExpressionStmt
// AST-NEXT: |   | `-AssignOperatorExpr =
// AST-NEXT: |   |   |-UnaryOperatorExpr prefix *
// AST-NEXT: |   |   | `-NamedIdentExpr r
// AST-NEXT: |   |   `-IntegerLiteralExpr 3
// AST-NEXT: |   `-ReturnStmt
// AST-NEXT: |     `-BinaryOperatorExpr +
// AST-NEXT: |       |-NamedIdentExpr q
// AST-NEXT: |       `-ChainExpr 't.1'
// AST-NEXT: |         |-NamedIdentExpr t
// AST-NEXT: |         `-Step .1  tuple-index
// AST-NEXT: |-FunctionDecl  later_lines(y: i32) -> i32
// AST-NEXT: | |-ParamDecl y: i32
// AST-NEXT: | `-CompoundStmt (4)
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var t
// AST-NEXT: |   |   `-TupleLiteralExpr (2)
// AST-NEXT: |   |     |-NamedIdentExpr y
// AST-NEXT: |   |     `-NamedIdentExpr y
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var z
// AST-NEXT: |   |   `-ChainExpr 't.0'
// AST-NEXT: |   |     |-NamedIdentExpr t
// AST-NEXT: |   |     `-Step .0  tuple-index
// AST-NEXT: |   |-ExpressionStmt
// AST-NEXT: |   | `-UnaryOperatorExpr prefix -
// AST-NEXT: |   |   `-NamedIdentExpr z
// AST-NEXT: |   `-ReturnStmt
// AST-NEXT: |     `-NamedIdentExpr z
// AST-NEXT: |-FunctionDecl  paren_line(y: i32) -> i32
// AST-NEXT: | |-ParamDecl y: i32
// AST-NEXT: | `-CompoundStmt (4)
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var t
// AST-NEXT: |   |   `-TupleLiteralExpr (2)
// AST-NEXT: |   |     |-NamedIdentExpr y
// AST-NEXT: |   |     `-NamedIdentExpr y
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var z
// AST-NEXT: |   |   `-ChainExpr 't.1'
// AST-NEXT: |   |     |-NamedIdentExpr t
// AST-NEXT: |   |     `-Step .1  tuple-index
// AST-NEXT: |   |-ExpressionStmt
// AST-NEXT: |   | `-NamedIdentExpr z
// AST-NEXT: |   `-ReturnStmt
// AST-NEXT: |     `-NamedIdentExpr z
// AST-NEXT: |-FunctionDecl  infix_continues(y: i32) -> bool
// AST-NEXT: | |-ParamDecl y: i32
// AST-NEXT: | `-CompoundStmt (2)
// AST-NEXT: |   |-DeclStmt
// AST-NEXT: |   | `-VariableDecl var t
// AST-NEXT: |   |   `-TupleLiteralExpr (2)
// AST-NEXT: |   |     |-NamedIdentExpr y
// AST-NEXT: |   |     `-NamedIdentExpr y
// AST-NEXT: |   `-ReturnStmt
// AST-NEXT: |     `-BinaryOperatorExpr ==
// AST-NEXT: |       |-ChainExpr 't.0'
// AST-NEXT: |       | |-NamedIdentExpr t
// AST-NEXT: |       | `-Step .0  tuple-index
// AST-NEXT: |       `-ChainExpr 't.1'
// AST-NEXT: |         |-NamedIdentExpr t
// AST-NEXT: |         `-Step .1  tuple-index
// AST-NEXT: `-FunctionDecl  main() -> i32
// AST-NEXT:   `-CompoundStmt (5)
// AST-NEXT:     |-ConditionalStmt
// AST-NEXT:     | |-cond
// AST-NEXT:     | | `-BinaryOperatorExpr !=
// AST-NEXT:     | |   |-CallExpr (1 args)
// AST-NEXT:     | |   | |-NamedIdentExpr deref_after_tuple
// AST-NEXT:     | |   | `-IntegerLiteralExpr 4
// AST-NEXT:     | |   `-IntegerLiteralExpr 7
// AST-NEXT:     | `-then
// AST-NEXT:     |   `-CompoundStmt (1)
// AST-NEXT:     |     `-ReturnStmt
// AST-NEXT:     |       `-IntegerLiteralExpr 1
// AST-NEXT:     |-ConditionalStmt
// AST-NEXT:     | |-cond
// AST-NEXT:     | | `-BinaryOperatorExpr !=
// AST-NEXT:     | |   |-CallExpr (1 args)
// AST-NEXT:     | |   | |-NamedIdentExpr later_lines
// AST-NEXT:     | |   | `-IntegerLiteralExpr 5
// AST-NEXT:     | |   `-IntegerLiteralExpr 5
// AST-NEXT:     | `-then
// AST-NEXT:     |   `-CompoundStmt (1)
// AST-NEXT:     |     `-ReturnStmt
// AST-NEXT:     |       `-IntegerLiteralExpr 2
// AST-NEXT:     |-ConditionalStmt
// AST-NEXT:     | |-cond
// AST-NEXT:     | | `-UnaryOperatorExpr prefix !
// AST-NEXT:     | |   `-CallExpr (1 args)
// AST-NEXT:     | |     |-NamedIdentExpr infix_continues
// AST-NEXT:     | |     `-IntegerLiteralExpr 6
// AST-NEXT:     | `-then
// AST-NEXT:     |   `-CompoundStmt (1)
// AST-NEXT:     |     `-ReturnStmt
// AST-NEXT:     |       `-IntegerLiteralExpr 3
// AST-NEXT:     |-ConditionalStmt
// AST-NEXT:     | |-cond
// AST-NEXT:     | | `-BinaryOperatorExpr !=
// AST-NEXT:     | |   |-CallExpr (1 args)
// AST-NEXT:     | |   | |-NamedIdentExpr paren_line
// AST-NEXT:     | |   | `-IntegerLiteralExpr 8
// AST-NEXT:     | |   `-IntegerLiteralExpr 8
// AST-NEXT:     | `-then
// AST-NEXT:     |   `-CompoundStmt (1)
// AST-NEXT:     |     `-ReturnStmt
// AST-NEXT:     |       `-IntegerLiteralExpr 4
// AST-NEXT:     `-ReturnStmt
// AST-NEXT:       `-IntegerLiteralExpr 0
// AST: -- 0 error(s), 0 warning(s) --
//
// -- diagnostics (order matches emission order) --
// AST: {{.*}}:23:5: warning [SC268W]: expression result unused; the statement has no effect
// AST: {{.*}}:23:5: note [I900N]: a newline ends a statement: an operator that continues the line above belongs at the end of that line
// AST: {{.*}}:30:6: warning [SC268W]: expression result unused; the statement has no effect
// AST: {{.*}}:30:6: note [I900N]: a newline ends a statement: an operator that continues the line above belongs at the end of that line
// END-GENERATED-CHECKS(AST)
