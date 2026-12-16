// The body reading of a `{` in a head wins wherever it parses: braces whose
// content can be statements, `{ }` before a statement or a block when the
// name is a value, a label before a loop, and `.V { } {` (no name to ask).

struct P { pub var a: i32 }
enum E { A, B }

const FLAG: bool = true

fn f(ready: bool, c: bool, e: E) -> i32 {
    var r = 0
    if ready { } { r += 1 }
    if c { } r += 1
    var k = 3
    match k {
        case 3 { r += 1 }
        default { }
    }
    if c {
        outer: for x in 0..2 {
            r += 1
            break outer
        }
    }
    if e == .B { } { r += 1 }
    if FLAG { } { r += 1 }
    for x in 0..k { } { r += 1 }
    return r                                       // 7
}

fn main() -> i32 {
    return f(true, true, E::A)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: %kairo %s --type-check-only --print-ast=flat 2>&1 | %FileCheck %s --check-prefix=TREE
// TREE: fn f(
// TREE-SAME: if ready {}; { r += 1 };
// TREE-SAME: if c {}; r += 1;
// TREE-SAME: match k { case 3 { r += 1 } default {} };
// TREE-SAME: outer: for x in 0..2 {
// TREE-SAME: if e == .B {}; { r += 1 };
// TREE-SAME: if FLAG {}; { r += 1 };
// TREE-SAME: for x in 0..k {}; { r += 1 };

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 7
