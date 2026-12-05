// `<` after a `::`-qualified name is decided against the qualifying scope's
// entry in the file's index: an in-file module, a nested module, a class (its
// static generic method), a global-root path, and a name written inside a
// module. A generic there commits generic arguments whatever follows the
// list, so `lib::pick<i32> + 1` is not `lib::pick < i32 > +1`. A variable
// there commits a comparison even where a tentative list would have fit.

module lib {
    var val: i32 = 4

    fn plain() -> i32 {
        return 0
    }

    fn <T> pick() -> i32 {
        return 1
    }

    module inner {
        fn <T> deep() -> i32 {
            return 2
        }
    }

    fn inside() -> i32 {
        var p = pick<i32> + 1
        var q = inner::deep<i32> + 1
        return 0
    }
}

class C {
    static fn <T> m() -> i32 {
        return 3
    }
}

fn main() -> i32 {
    var lim = 3
    var a   = lib::pick<i32> + 1
    var b   = lib::inner::deep<i32> + 1
    var c   = C::m<i32> + 1
    var d   = ::lib::pick<i32> + 1
    var e   = lib::val < lim > (lim)
    var f   = lib::plain < lim
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=TREE --implicit-check-not=RecoveryExpr
//
// TREE-LABEL: VariableDecl var p
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: NamedIdentExpr pick<i32>
// TREE-NEXT: GenericArg 'i32'
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var q
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'inner::deep<i32>'
// TREE-NEXT: NamedIdentExpr inner
// TREE-NEXT: Step ::deep<i32>
// TREE-NEXT: IntegerLiteralExpr 1
//
// TREE-LABEL: VariableDecl var a
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'lib::pick<i32>'
// TREE-NEXT: NamedIdentExpr lib
// TREE-NEXT: Step ::pick<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var b
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'lib::inner::deep<i32>'
// TREE-NEXT: NamedIdentExpr lib
// TREE-NEXT: Step ::inner
// TREE-NEXT: Step ::deep<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var c
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr 'C::m<i32>'
// TREE-NEXT: NamedIdentExpr C
// TREE-NEXT: Step ::m<i32>
// TREE-NEXT: IntegerLiteralExpr 1
// TREE-LABEL: VariableDecl var d
// TREE-NEXT: BinaryOperatorExpr +
// TREE-NEXT: ChainExpr '::lib::pick<i32>'
// TREE-NEXT: ChainExpr '::lib'
// TREE-NEXT: Step ::lib
// TREE-NEXT: Step ::pick<i32>
// TREE-NEXT: IntegerLiteralExpr 1
//
// a variable: `<` compares, though `<lim>` followed by `(` would fit a list
// TREE-LABEL: VariableDecl var e
// TREE-NEXT: BinaryOperatorExpr >
// TREE-NEXT: BinaryOperatorExpr <
// TREE-NEXT: ChainExpr 'lib::val'
// TREE-NEXT: NamedIdentExpr lib
// TREE-NEXT: Step ::val
// TREE-NEXT: NamedIdentExpr lim
// TREE-NEXT: NamedIdentExpr lim
// a non-generic function: no list fits, `<` compares
// TREE-LABEL: VariableDecl var f
// TREE-NEXT: BinaryOperatorExpr <
// TREE-NEXT: ChainExpr 'lib::plain'
// TREE-NEXT: NamedIdentExpr lib
// TREE-NEXT: Step ::plain
// TREE-NEXT: NamedIdentExpr lim
// TREE: -- 0 error(s), 0 warning(s) --
