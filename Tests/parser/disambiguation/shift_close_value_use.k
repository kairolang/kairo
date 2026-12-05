// A generic argument list whose last argument closes with `>>`, ending a
// line, keeps its generic reading. The `>>` closes the list around it too,
// and the newline after it ended the statement only when the list closed
// with a single `>`: the outer list's newline guard skipped it, the token
// after the arguments was the next line's first, and an unknown name rolled
// back to comparisons (S052E at the first argument, or a silent
// `b < c<i32>` for one argument). Bare and `::`-qualified names, one and two
// arguments, a deeper `>>>`, inside parentheses across lines, and a type
// position for comparison.

fn main() -> i32 {
    var e1 = a::b<i32, a::c<i32>>
    var e2 = b<i32, c<i32>>
    var e3 = b<c<i32>>
    var e4 = a::b<c<i32>, d<i32>>
    var e5 = a::b<i32, a::c<a::d<i32>>>
    var e6 = f(b<i32, c<i32>>
               , 2)
    var v: vec<vec<i32>>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=AST
// AST:      VariableDecl var e1
// AST-NEXT: ChainExpr 'a::b<i32, a::c<i32>>'
// AST:      VariableDecl var e2
// AST-NEXT: NamedIdentExpr b<i32, c<i32>>
// AST:      VariableDecl var e3
// AST-NEXT: NamedIdentExpr b<c<i32>>
// AST:      VariableDecl var e4
// AST-NEXT: ChainExpr 'a::b<c<i32>, d<i32>>'
// AST:      VariableDecl var e5
// AST-NEXT: ChainExpr 'a::b<i32, a::c<a::d<i32>>>'
// AST:      VariableDecl var e6
// AST-NEXT: CallExpr (2 args)
// AST-NEXT: NamedIdentExpr f
// AST-NEXT: NamedIdentExpr b<i32, c<i32>>
// AST:      VariableDecl var v
// AST:      ReturnStmt
// AST: -- 0 error(s), 0 warning(s) --
