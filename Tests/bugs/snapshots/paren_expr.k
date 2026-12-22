// Redundant parentheses around an expression change nothing.
//
//
// The checks below are generated from compiler output and pin the tree and the
// diagnostics for this input, so a change to either is noticed. An intended
// change regenerates them with Tests/gen_checks.py.
//
//
//
//
//
// BEGIN-GENERATED-CHECKS(AST) mode=ast loose-position loose-message -- regenerate with Tests/gen_checks.py, do not hand-edit
// RUN: { %kairo %s --type-check-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=AST
// AST: ============== AST (tree) for fid 0 ==============
// AST-NEXT: TranslationUnit '{{.*}}'(fid=0)
// AST-NEXT: `-FunctionDecl  main()
// AST-NEXT:   `-CompoundStmt (2)
// AST-NEXT:     |-ExpressionStmt
// AST-NEXT:     | `-CallExpr (1 args)
// AST-NEXT:     |   |-NamedIdentExpr foo
// AST-NEXT:     |   `-NamedIdentExpr bar
// AST-NEXT:     `-DeclStmt
// AST-NEXT:       `-VariableDecl var x
// AST-NEXT:         `-IntegerLiteralExpr 1
// AST: -- 0 error(s), 0 warning(s) --
//
// -- diagnostics (order matches emission order) --
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R020E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R020E]:
// END-GENERATED-CHECKS(AST)

fn main() {
    foo((bar))
    var x = (((1)))
}
