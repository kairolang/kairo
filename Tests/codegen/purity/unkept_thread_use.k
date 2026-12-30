// The first use of a `thread` variable in each thread runs its initializer.
// That is an error in a function that promised `const` or `@pure`, and so is
// the call of an unpromised function that does it.

ffi "c++" import "inputs/unkept/cells.hh"

import self::inputs::unkept::thread_use::*

@pure
@no_inline
fn written() -> i32 {
    return late
}

@pure
@no_inline
fn of_cxx() -> i32 {
    return counted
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
// CHECK: unkept_thread_use.k:12:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot use the 'thread' variable 'late'
// CHECK: unkept_thread_use.k:18:{{[0-9]+}}: error [SC200E]: 'of_cxx' is @pure, so it cannot use the 'thread' variable 'counted'
// CHECK: unkept_thread_use.k:24:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
