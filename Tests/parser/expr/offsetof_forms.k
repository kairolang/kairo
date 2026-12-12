// `offsetof` takes one prefix-level operand, parenthesized or not, that
// reaches a field: `S.a.b`, `p->f`, an element's field. Binary operators
// after it apply to its result. Which form it is (a type or an object at
// the head) is name resolution's, so the tree holds the place as written.

fn f() {
    var a = offsetof S.a.b
    var b = offsetof(p->f)
    var c = offsetof p->f + 1
    var d = offsetof xs[2].y
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=AST
// AST:      VariableDecl var a
// AST-NEXT: {{.*}}`-OffsetOfExpr
// AST-NEXT: {{.*}}`-ChainExpr 'S.a.b'
// AST:      VariableDecl var b
// AST-NEXT: {{.*}}`-OffsetOfExpr
// AST-NEXT: {{.*}}`-ChainExpr 'p->f'
// AST:      VariableDecl var c
// AST-NEXT: {{.*}}`-BinaryOperatorExpr +
// AST-NEXT: {{.*}}|-OffsetOfExpr
// AST:      VariableDecl var d
// AST-NEXT: {{.*}}`-OffsetOfExpr
// AST-NEXT: {{.*}}`-ChainExpr
// AST-NOT:  error [
