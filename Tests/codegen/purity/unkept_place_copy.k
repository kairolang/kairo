// An argument that is a place is copied into a by-value parameter, whatever
// expression names the place. That is an error in a function that promised
// `const` or `@pure`, and so is the call of an unpromised function that does
// it.

import self::inputs::unkept::place_copy::*

@pure
@no_inline
fn written(p: *Item) -> i32 {
    return take(*p)
}

@pure
@no_inline
fn of_a_choice(const a: Item, const b: Item, c: bool) -> i32 {
    return take(if c => a else => b)
}

@pure
@no_inline
fn through_plain(p: *Item) -> i32 {
    return plain(p)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="[SC200W]"
// CHECK: unkept_place_copy.k:11:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot copy a 'Item' into a parameter
// CHECK: unkept_place_copy.k:17:{{[0-9]+}}: error [SC200E]: 'of_a_choice' is @pure, so it cannot copy a 'Item' into a parameter
// CHECK: unkept_place_copy.k:23:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
