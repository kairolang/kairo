// A signature whose parameters are types only is a forward declaration.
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
// AST-NEXT: `-FunctionDecl  foo(i32, f64) -> i32
// AST-NEXT:   |-ParamDecl i32
// AST-NEXT:   `-ParamDecl f64
// AST: -- 0 error(s), 0 warning(s) --
// END-GENERATED-CHECKS(AST)

fn foo(i32, f64) -> i32
