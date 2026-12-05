// The init clause of a C-style `for` is a declaration, so it takes the
// pointer shorthand a `var` statement takes, at any depth and with
// `unsafe`: `for var unsafe **it = pp; ...` is the form SC226W's fix-it
// writes for a for-init bound to an unsafe pointer to an unsafe pointer.
// The `var` statements below are the same declarations outside a loop.

fn main() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var p: unsafe *i32 = unsafe &a[0]
    var pp: unsafe *unsafe *i32 = unsafe &p
    var *s = &a[1]
    var **ss = &s
    var unsafe *q = p
    var unsafe **qq = pp
    var sum = 0
    for var unsafe *it = p; sum < 6; it = unsafe (it + 1) {
        sum += unsafe *it
    }
    for var unsafe **jt = pp; sum < 7; sum += 1 {
        sum += unsafe **jt - 1
    }
    for var *kt = s; sum < 9; sum += *kt {
    }
    for const **lt = ss; sum < 11; sum += **lt {
    }
    // 1 + 2 + 3 = 6, then 7, 9, 11; plus 1 + 1 from q and qq
    return sum + unsafe *q + unsafe **qq
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: %kairo %s --syntax-only --print-ast=tree 2>&1 | %FileCheck %s --check-prefix=TREE
// TREE: IndexedForStmt
// TREE-NEXT: DeclStmt
// TREE-NEXT: VariableDecl var unsafe *it
// TREE: IndexedForStmt
// TREE-NEXT: DeclStmt
// TREE-NEXT: VariableDecl var unsafe **jt
// TREE: IndexedForStmt
// TREE-NEXT: DeclStmt
// TREE-NEXT: VariableDecl var *kt
// TREE: IndexedForStmt
// TREE-NEXT: DeclStmt
// TREE-NEXT: VariableDecl const **lt
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 13
