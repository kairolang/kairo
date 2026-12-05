// `<` after a path headed by an import's module handle is decided against
// the imported file's index: `import m` binds `m` to m.k, `import m as q`
// binds `q`, `import pkg::b` binds `b`, a path past the file
// (`import m::inner`) or a brace item (`import m::{Box as B}`) binds its
// last name or alias to the module or class it names there. A generic
// there commits generic arguments whatever follows the list, so
// `m::g<i32> + 1` is not `m::g < i32 > +1`. A variable there commits a
// comparison even where a tentative list would have fit.

import m
import m as q
import m::inner
import m::{Box as B}
import pkg::b

fn main() -> i32 {
    var lim = 3
    var a   = m::g<i32> + 1
    var c   = q::g<i32> + 1
    var d   = m::inner::f<i32> + 1
    var e   = inner::f<i32> + 1
    var f   = B::make<i32> + 1
    var h   = b::h<i32> + 1
    var w   = m::v < lim > (lim)
    var x   = m::plain < lim
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -I %S --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=TREE --implicit-check-not=RecoveryExpr
//
// TREE-LABEL: VariableDecl var a
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'm::g<i32>'
// TREE-NEXT: NamedIdentExpr m
// TREE-NEXT: Step ::g<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var c
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'q::g<i32>'
// TREE-NEXT: NamedIdentExpr q
// TREE-NEXT: Step ::g<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var d
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'm::inner::f<i32>'
// TREE-NEXT: NamedIdentExpr m
// TREE-NEXT: Step ::inner
// TREE-NEXT: Step ::f<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var e
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'inner::f<i32>'
// TREE-NEXT: NamedIdentExpr inner
// TREE-NEXT: Step ::f<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var f
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'B::make<i32>'
// TREE-NEXT: NamedIdentExpr B
// TREE-NEXT: Step ::make<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var h
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'b::h<i32>'
// TREE-NEXT: NamedIdentExpr b
// TREE-NEXT: Step ::h<i32>
// TREE-NEXT: IntegerLiteralExpr 1
//
// a variable: `<` compares, though `<lim>` followed by `(` would fit a list
// TREE-LABEL: VariableDecl var w
// TREE-NEXT: BinaryOperatorExpr >
// TREE-NEXT: BinaryOperatorExpr <
// TREE-NEXT: ChainExpr 'm::v'
// TREE-NEXT: NamedIdentExpr m
// TREE-NEXT: Step ::v
// TREE-NEXT: NamedIdentExpr lim
// TREE-NEXT: NamedIdentExpr lim
// a non-generic function: no list fits, `<` compares
// TREE-LABEL: VariableDecl var x
// TREE-NEXT: BinaryOperatorExpr <
// TREE-NEXT: ChainExpr 'm::plain'
// TREE-NEXT: NamedIdentExpr m
// TREE-NEXT: Step ::plain
// TREE-NEXT: NamedIdentExpr lim
// TREE: -- 0 error(s), 0 warning(s) --
