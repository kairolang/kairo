// An operand that a user operator takes by value is copied. That is an error
// in a function that promised `const` or `@pure`, and so is the call of an
// unpromised function that does it.

import self::inputs::unkept::operand_copy::*

@pure
@no_inline
fn written(const a: Item, const b: Item) -> i32 {
    return a + b
}

@pure
@no_inline
fn through_plain(const a: Item, const b: Item) -> i32 {
    return plain(a, b)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_operand_copy.k:10:12: error [SC200E]: 'written' is @pure, so it cannot copy a 'const Item' into a parameter
// CHECK: unkept_operand_copy.k:10:16: error [SC200E]: 'written' is @pure, so it cannot copy a 'const Item' into a parameter
// CHECK: unkept_operand_copy.k:16:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
