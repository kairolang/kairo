// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s
// A match arm has no pointer binder: `*x` is a for-loop and destructuring
// binder only, so `case var *x` is S062E at the `var`.

fn pick(n: i32) -> i32 {
    // CHECK: match_pointer_binder_refused.k:[[#@LINE+3]]:{{[0-9]+}}: error [S062E]: expected a binding name after 'var'/'const' in pattern
    // CHECK: match_pointer_binder_refused.k:[[#@LINE+3]]:{{[0-9]+}}: error [S062E]: expected a binding name after 'var'/'const' in pattern
    return match n {
        case var *x => 1
        case var unsafe *y => 2
        default => 0
    }
}
