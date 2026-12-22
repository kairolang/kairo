// A generic function declared after a global on the same line stays in the tree.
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
// AST-NEXT: |-DeclStmt
// AST-NEXT: | `-VariableDecl var scale
// AST-NEXT: |   `-IntegerLiteralExpr 3
// AST-NEXT: `-FunctionDecl <T> gen(v: T) -> T
// AST-NEXT:   |-GenericParamDecl 'T'
// AST-NEXT:   |-ParamDecl v: T
// AST-NEXT:   `-CompoundStmt (1)
// AST-NEXT:     `-ReturnStmt
// AST-NEXT:       `-NamedIdentExpr v
// AST: -- 0 error(s), 0 warning(s) --
// END-GENERATED-CHECKS(AST)

var scale = 3 fn <T> gen(v: T) -> T { return v }


/*
the indexer keeps gen in step after `var scale`
*/
