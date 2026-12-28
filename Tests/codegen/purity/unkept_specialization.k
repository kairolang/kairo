// A call names a generic function that is @pure, and a specialization that
// promises nothing answers it. That is an error in a function that promised
// `const` or `@pure`, and so is the call of an unpromised function that does
// it.

import self::inputs::unkept::specialization::*

@pure
@no_inline
fn written() -> i32 {
    return pick<i64>(1)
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
// CHECK: unkept_specialization.k:11:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot call 'pick'
// CHECK: specialization.k:12:{{[0-9]+}}: note{{.*}}: this specialization answers the call; 'written' may call it when it is @pure too
// CHECK: unkept_specialization.k:17:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
