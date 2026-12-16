// RUN: %kfmt --stdout %s | diff -u %S/expected/head_brace_initializer.k -
// RUN: %kfmt --check %S/expected/head_brace_initializer.k
// RUN: %kairo %S/expected/head_brace_initializer.k --type-check-only --print-ast=flat 2>&1 | %FileCheck %s
//
// A head whose value ends in an initializer (`if P { a: 1 }.a == 1 {`) is laid
// out like any other condition, and the result reads back the same tree.
// CHECK: if P { a: 1 }.a == 1 { r += 1 };
// CHECK-SAME: for x in 0..P { a: 3 }.a { s += x };
// CHECK-SAME: while P { a: i }.a < 3 { i += 1 };
// CHECK-SAME: match Q {  } { default { r += 1 } };
// CHECK-SAME: if D {  }.a == 7 { r += 1 };

struct P { pub var a: i32 }
struct D { pub var a: i32 = 7 }
struct Q { }

fn main() -> i32 {
    var r = 0
    if P { a: 1 }.a == 1 {
        r += 1
    }

    var s = 0
    for x in 0..P { a: 3 }.a {
        s += x
    }

    var i = 0
    while P { a: i }.a < 3 {
        i += 1
    }

    match Q { } {
        default {
            r += 1
        }
    }

    if D { }.a == 7 {
        r += 1
    }

    return r + s + i
}
