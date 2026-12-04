// A pack expands with a postfix `...` (`args...`). `...args` puts the `...`
// on the wrong side: S107E with a fix-it, and the call still parses as the expansion.
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s
//
fn <T, ...U> postfix_form(...args: U) {
    sink<T>(mem, args...)
}
fn <T, ...U> prefix_form(...args: U) {
    sink<T>(mem, ...args)
}

// CHECK-NOT: error
// CHECK: spread_prefix_and_postfix.k:9:18: error [S107E]: a pack is expanded with '...' after it
// CHECK-NOT: error
