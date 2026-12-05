// A `?` after generic arguments that close on `>>` is the outer type's: the
// `>>` closes the inner list and the list around it, so the suffix follows
// both. Spaced closers (`> >`) and the three-closer form (`>>` then `>`)
// parse the same way. `>>` and `>>=` in expressions stay shifts.

class <T> Inner {
    var v: i32 = 0
}

class <T> Box {
    var v: i32 = 0
}

fn main() -> i32 {
    var a: Box<Inner<i32>>?           = null
    var b: Box<Inner<i32> >?          = null
    var c: Box<Box<Inner<i32>>>?      = null
    var d: Box<Box<Box<Inner<i32>>>>? = null
    var e: Box<*Inner<i32>>?          = null
    var f: Box<Inner<i32>?>?          = null
    var s                             = 64 >> 1
    s >>= 1
    if a? || b? || c? || d? || e? || f? {
        return 1
    }

    return s - 16
}

// AST: VariableDecl var a
// AST-NEXT: NullableType 'Box<Inner<i32>>?'
// AST-NEXT: ChainType 'Box<Inner<i32>>'
// AST: VariableDecl var b
// AST-NEXT: NullableType 'Box<Inner<i32>>?'
// AST: VariableDecl var c
// AST-NEXT: NullableType 'Box<Box<Inner<i32>>>?'
// AST: VariableDecl var d
// AST-NEXT: NullableType 'Box<Box<Box<Inner<i32>>>>?'
// AST-NEXT: ChainType 'Box<Box<Box<Inner<i32>>>>'
// AST: VariableDecl var e
// AST-NEXT: NullableType 'Box<*Inner<i32>>?'
// AST: VariableDecl var f
// AST-NEXT: NullableType 'Box<Inner<i32>?>?'
// AST-NEXT: ChainType 'Box<Inner<i32>?>'

// DIAG-NOT: error

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s --print-ast=tree 2>/dev/null || true; } | %FileCheck %s --check-prefix=AST
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
