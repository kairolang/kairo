// A name a module imports without `pub` is not part of its surface: a
// qualified path to it in a type is still "no type named", as in an
// expression.

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

import mid

// CHECK: not_reexported.k:[[@LINE+1]]:{{[0-9]+}}: error [R025E]: no type named 'Hidden' in 'mid'
fn f(h: mid::Hidden) { }

fn main() -> i32 {
    // CHECK: not_reexported.k:[[@LINE+1]]:{{[0-9]+}}: error [R025E]: no type named 'Hidden' in 'mid'
    var x: mid::Hidden
    return 0
}
