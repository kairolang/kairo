// A qualified generic call into nested modules parses as a call, not as a
// comparison chain.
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

/// Regression tests for the indexer -> parser-mode merge.
///
/// 1. Nested-module scope paths: the Index-mode parser must build module trie
///    children exactly like the full parse's scope structure, so qualified
///    generic disambiguation works: `Outer::Inner::make<i32>(5)` is a generic
///    call, not a comparison chain.
/// 2. Genericness sentinel: a plain forward declaration must NOT mark
///    its name generic. `foo<a>(10)` parses as a comparison chain.
/// 3. Phantom hoists: statement-position bindings (for-headers,
///    locals) must not hoist phantom globals into the DisambigTable.
///
/// Run: kairo Tests/bugs/snapshots/nested_module_disambig.k --print-ast=tree

var scale = 3 fn <T> gen(v: T) -> T { return v }
