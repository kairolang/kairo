// What a call or a user `op []` gives is not the function's own, so a write to
// it is a write to memory. That is an error in a function that promised
// `const` or `@pure`, and so is the call of an unpromised function that does
// it.

ffi "c++" import "inputs/unkept/cells.hh"

import self::inputs::unkept::given_write::*

@pure
@no_inline
fn written(c: Cells) -> i32 {
    c[0] = c[0] + 1
    return 1
}

@pure
@no_inline
fn of_a_call() -> i32 {
    place(0) = 5
    return 1
}

@pure
@no_inline
fn through_plain(c: Cells) -> i32 {
    return plain(c)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="[SC200W]"
// CHECK: unkept_given_write.k:13:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot assign through a pointer
// CHECK: unkept_given_write.k:20:{{[0-9]+}}: error [SC200E]: 'of_a_call' is @pure, so it cannot assign through a pointer
// CHECK: unkept_given_write.k:27:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
