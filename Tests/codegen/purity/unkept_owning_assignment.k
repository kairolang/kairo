// The assignment of a value that owns something runs its copy. That is an
// error in a function that promised `const` or `@pure`.

import self::inputs::unkept::owning_assignment::*

@pure
@no_inline
fn written(p: Item, const b: Item) -> i32 {
    p = b
    return p.x
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_owning_assignment.k:9:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot assign a 'Item'
