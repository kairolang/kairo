// In a head (if, else if, while, for, match, an if expression), braces after
// a type name are its initializer when nothing else can parse: `{ name: v }`,
// since a block cannot start with a label that stands before no loop, when
// more of the head follows the `}`; `{ }` when what follows cannot start a
// statement (`.a`, `== x`, `=>`), or is `{` and the name is a type.

struct P { pub var a: i32 }
struct D { pub var a: i32 = 7 }
struct Q { }
enum E { A { v: i32 }, B }

fn main() -> i32 {
    var r = 0
    if P { a: 1 }.a == 1 { r += 1 }
    var s = 0
    for x in 0..P { a: 3 }.a { s += x }
    if s == 3 { r += 1 }
    var i = 0
    while P { a: i }.a < 3 { i += 1 }
    if i == 3 { r += 1 }
    var t = if P { a: 2 }.a == 2 => 1 else => 0
    r += t
    match P { a: 4 }.a {
        case 4 { r += 1 }
        default { }
    }
    var e: E = .A { v: 5 }
    if e == .A { v: 5 } { r += 1 }
    match Q { } {
        default { r += 1 }
    }
    if D { }.a == 7 { r += 1 }
    if false { } else if P { a: 1 }.a == 1 { r += 1 }
    if P {
        a: 1,
    }.a == 1 {
        r += 1
    }
    return r                                       // 10
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: %kairo %s --type-check-only --print-ast=flat 2>&1 | %FileCheck %s --check-prefix=TREE
// TREE: fn main() -> i32 {
// TREE-SAME: if P { a: 1 }.a == 1 { r += 1 };
// TREE-SAME: for x in 0..P { a: 3 }.a { s += x };
// TREE-SAME: while P { a: i }.a < 3 { i += 1 };
// TREE-SAME: var t = if P { a: 2 }.a == 2 { 1 } else { 0 };
// TREE-SAME: match P { a: 4 }.a { case 4 { r += 1 } default {} };
// TREE-SAME: if e == .A { v: 5 } { r += 1 };
// TREE-SAME: match Q {  } { default { r += 1 } };
// TREE-SAME: if D {  }.a == 7 { r += 1 };
// TREE-SAME: if false {} else if P { a: 1 }.a == 1 { r += 1 };
// TREE-SAME: if P { a: 1 }.a == 1 { r += 1 };

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 10
