// A `?` after the parentheses of `sizeof (T)` belongs to the type, so the
// parentheses are the type's own: `sizeof (*i32)?` is the nullable pointer.
// A `)` followed by any other operator still closes the `sizeof`.

import std::io::println

fn main() -> i32 {
    var whole = sizeof (*i32)?
    var bare = sizeof *i32?
    println(f"pointer {whole == bare}")
    println(f"value {sizeof (i32)? == sizeof i32?}")
    println(f"paren {sizeof (i32?) == sizeof i32?}")
    println(f"times {sizeof(i32) * 3}")
    println(f"align {alignof (i64)? == alignof i64?}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s --check-prefix=AST
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// AST:      VariableDecl var whole
// AST-NEXT: SizeOfExpr *i32?
// AST:      VariableDecl var bare
// AST-NEXT: SizeOfExpr *i32?
// CHECK:      pointer true
// CHECK-NEXT: value true
// CHECK-NEXT: paren true
// CHECK-NEXT: times 12
// CHECK-NEXT: align true
