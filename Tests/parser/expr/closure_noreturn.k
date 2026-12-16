// A closure's `-> !` is kept on the tree: the dump shows it after the
// modifiers, and the source form prints it back, as for a function.

struct E { var code: i32 }

fn quit() -> ! { while true { } }

var halt        = fn () -> ! { quit() }
var halt_expr   = fn () -> ! = quit()
var halt_panics = fn (x: i32) panic(E) -> ! { panic E { code: x } }
var plain       = fn () -> i32 { return 1 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --check-prefix=TREE
// TREE: VariableDecl var halt
// TREE-NEXT: ClosureExpr -> !
// TREE: VariableDecl var halt_expr
// TREE-NEXT: ClosureExpr -> !
// TREE: VariableDecl var halt_panics
// TREE-NEXT: ClosureExpr panic(E) -> !
// TREE: VariableDecl var plain
// TREE-NEXT: ClosureExpr ->  i32
// RUN: { %kairo %s --syntax-only --print-ast=canonical 2>&1 || true; } | %FileCheck %s --check-prefix=SRC
// SRC: var halt = fn() -> ! { quit() }
// SRC-NEXT: var halt_expr = fn() -> ! = quit()
// SRC-NEXT: var halt_panics = fn(x: i32) panic(E) -> ! {
// SRC: var plain = fn() -> i32 { return 1 }
