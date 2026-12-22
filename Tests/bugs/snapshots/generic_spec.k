// Function and class specialization syntax parses, and a specialization needs a
// visible primary template (R042E).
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
// AST-NEXT: |-FunctionDecl <T> sum(items: [T]) -> T
// AST-NEXT: | |-GenericParamDecl 'T'
// AST-NEXT: | `-ParamDecl items: [T]
// AST-NEXT: |-FunctionDecl  sum [spec=explicit <i32>](items: [i32]) -> i32
// AST-NEXT: | `-ParamDecl items: [i32]
// AST-NEXT: |-ClassDecl Box [spec=explicit <T>]
// AST-NEXT: | `-FieldDecl var value: T
// AST-NEXT: |-ClassDecl Box [spec=explicit <i32>]
// AST-NEXT: | `-FieldDecl var value: i32
// AST-NEXT: `-ClassDecl Box [spec=explicit <[T]>]
// AST-NEXT:   `-FieldDecl var value: [T]
// AST: -- 0 error(s), 0 warning(s) --
//
// -- diagnostics (order matches emission order) --
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R042E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R021E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R021E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R042E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R042E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R021E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R021E]:
// END-GENERATED-CHECKS(AST)

fn <T> sum(items: [T]) -> T

fn <> sum<i32>(items: [i32]) -> i32

class <> Box<T> {
    var value: T
}

class <> Box<i32> {
    var value: i32
}

class <> Box<[T]> {
    var value: [T]
}
