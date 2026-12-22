// A class body keeps its fields and methods, in source order.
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
// AST-NEXT: `-ClassDecl Point
// AST-NEXT:   |-FieldDecl var x: i32
// AST-NEXT:   |-FieldDecl var y: i32
// AST-NEXT:   `-FunctionDecl  dist() -> f64
// AST-NEXT:     `-CompoundStmt (1)
// AST-NEXT:       `-ExpressionStmt
// AST-NEXT:         `-FloatingLiteralExpr 0
// AST: -- 0 error(s), 0 warning(s) --
//
// -- diagnostics (order matches emission order) --
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [SC104E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: note [SC104N]:
// END-GENERATED-CHECKS(AST)

class Point {
    var x: i32
    var y: i32
    fn dist() -> f64 { 0.0 }
}
