// Each shape a Kairo macro gives a C macro use (`W!`) parses to one
// integer literal per copy the expansion makes, each printed as `W!`
// until Sema gives it a value: a substituted argument is copied once per
// use of its parameter, a macro body's use is one per expansion, a builtin
// that returns an argument returns the literal, and one that only counts
// its arguments leaves none. A use is a literal pattern too.

ffi "c" import "w.h"

macro sq!(x) { x * x }
macro m! { W! }

fn sq_arg() -> i32 { return sq!(W!) }

fn body_use() -> i32 { return m! + m! }

fn nested() -> i32 { return sq!(sq!(W!)) }

fn first_arg() -> i32 { return first!(W!, 2) }

fn counted() -> i32 { return count!(W!, W!) }

fn pattern(x: i32) -> i32 {
    match x {
        case W! { return 1 }
        case -W! { return 2 }
        default { return 0 }
    }
}

fn main() -> i32 { return sq_arg() + body_use() + nested() + first_arg() + counted() + pattern(3) }

// --- lit wiring -----------------------------------------------------------
// --syntax-only: the values are Sema's; this pins only what the parser builds.
// RUN: { %kairo %s --syntax-only --print-ast=tree 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-LABEL: FunctionDecl  sq_arg()
// CHECK:        BinaryOperatorExpr *
// CHECK-NEXT:     |-IntegerLiteralExpr W!
// CHECK-NEXT:     `-IntegerLiteralExpr W!
// CHECK-LABEL: FunctionDecl  body_use()
// CHECK:        BinaryOperatorExpr +
// CHECK-NEXT:     |-IntegerLiteralExpr W!
// CHECK-NEXT:     `-IntegerLiteralExpr W!
// CHECK-LABEL: FunctionDecl  nested()
// CHECK-COUNT-4: IntegerLiteralExpr W!
// CHECK-NOT:    IntegerLiteralExpr
// CHECK-LABEL: FunctionDecl  first_arg()
// CHECK:        ReturnStmt
// CHECK-NEXT:     `-IntegerLiteralExpr W!
// CHECK-LABEL: FunctionDecl  counted()
// CHECK:        ReturnStmt
// CHECK-NEXT:     `-IntegerLiteralExpr 2
// CHECK-LABEL: FunctionDecl  pattern(x: i32)
// CHECK:        case W!
// CHECK:        case -W!
// CHECK:        default
// CHECK: -- 0 error(s), 0 warning(s) --
