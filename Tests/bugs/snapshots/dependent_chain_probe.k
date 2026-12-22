// Brackets after a member or a path rooted at a type parameter parse as generic
// arguments, and an unbounded parameter grants no members (R051E).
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
// AST-NEXT: `-FunctionDecl <T> probe(a: T) -> i32
// AST-NEXT:   |-GenericParamDecl 'T'
// AST-NEXT:   |-ParamDecl a: T
// AST-NEXT:   `-CompoundStmt (5)
// AST-NEXT:     |-DeclStmt
// AST-NEXT:     | `-VariableDecl var b
// AST-NEXT:     |   `-UnaryOperatorExpr prefix &
// AST-NEXT:     |     `-NamedIdentExpr a
// AST-NEXT:     |-ExpressionStmt
// AST-NEXT:     | `-CallExpr (1 args)
// AST-NEXT:     |   |-ChainExpr 'a.get<i32>'
// AST-NEXT:     |   | |-NamedIdentExpr a
// AST-NEXT:     |   | `-Step .get<i32>
// AST-NEXT:     |   `-IntegerLiteralExpr 10
// AST-NEXT:     |-ExpressionStmt
// AST-NEXT:     | `-CallExpr (1 args)
// AST-NEXT:     |   |-ChainExpr 'b->get_lit<T>'
// AST-NEXT:     |   | |-NamedIdentExpr b
// AST-NEXT:     |   | `-Step ->get_lit<T>
// AST-NEXT:     |   `-IntegerLiteralExpr 20
// AST-NEXT:     |-ExpressionStmt
// AST-NEXT:     | `-CallExpr (1 args)
// AST-NEXT:     |   |-ChainExpr 'T::static_fn<20>'
// AST-NEXT:     |   | |-NamedIdentExpr T
// AST-NEXT:     |   | `-Step ::static_fn<20>
// AST-NEXT:     |   `-IntegerLiteralExpr 30
// AST-NEXT:     `-ReturnStmt
// AST-NEXT:       `-IntegerLiteralExpr 0
// AST: -- 0 error(s), 0 warning(s) --
//
// -- diagnostics (order matches emission order) --
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R051E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: note [R051N]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: error [R051E]:
// AST: {{.*}}:{{[0-9]+}}:{{[0-9]+}}: note [R051N]:
// END-GENERATED-CHECKS(AST)

/// Dependent postfix chains: chains rooted in a generic-parameter type. Every
/// `<...>` bracket below parses as generic arguments of its step.
///
/// A generic body is checked once, against its bounds (language/generics.mdx),
/// so the members of the unbounded `T` are refused at the definition:
///   - `a.get<i32>` on a receiver of type `T`
///   - `T::static_fn<20>`, a `T`-rooted path with a const generic argument
///
/// The tree above shows one ChainExpr for each chain.
///
///
///
/// Run: kairo Tests/bugs/snapshots/dependent_chain_probe.k --print-ast=tree

fn <T> probe(a: T) -> i32 {
    var b = &a

    // receiver `a` has type T: the `<` after `get` opens generic arguments.
    //
    a.get<i32>(10)

    // through a pointer, with the enclosing T as the generic ARG.
    b->get_lit<T>(20)

    // T-rooted static path with a const generic arg: `<20>` in expression
    // position.
    T::static_fn<20>(30)

    return 0
}
