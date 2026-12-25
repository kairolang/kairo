// A call that leaves out an argument of a C++ function runs the default. That
// is an error in a function that promised `const` or `@pure`, and so is the
// call of an unpromised function that does it.

ffi "c++" import "inputs/unkept/cells.hh"

import self::inputs::unkept::cxx_default::*

@pure
@no_inline
fn written() -> i32 {
    return called()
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
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="[SC200W]"
// CHECK: unkept_cxx_default.k:12:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot use the default of parameter 'a'
// CHECK: unkept_cxx_default.k:18:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
