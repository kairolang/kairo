// A value is built by a constructor that stops the program, and no call shows
// it. That is an error in a function that promised `const` or `@pure`, and so
// is the call of an unpromised function that does it.

import self::inputs::unkept::constructor_crash::*

@pure
@no_inline
fn written() -> i32 {
    var r: R
    return 1
}

@pure
@no_inline
fn through_plain() -> i32 {
    return plain()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_constructor_crash.k:10:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot call 'R'
// CHECK: unkept_constructor_crash.k:17:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
