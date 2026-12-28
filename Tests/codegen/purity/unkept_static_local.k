// The first call gives a `static` local its value, and every later call reads
// that one. That is an error in a function that promised `const` or `@pure`,
// and so is the call of an unpromised function that does it.

import self::inputs::unkept::static_local::*

@pure
@no_inline
fn written() -> i32 {
    static s: i32 = level
    return s
}

@pure
@no_inline
fn through_plain() -> i32 {
    return plain()
}

@pure
@no_inline
fn from_a_choice_and_places() -> i32 {
    static s: i32  = if level > 1 => 1 else => 2
    static a: *i32 = &own
    static e: *i32 = &row[level]
    return s
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_static_local.k:10:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot initialize 's' on its first call
// CHECK: unkept_static_local.k:17:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
// CHECK: unkept_static_local.k:23:{{[0-9]+}}: error [SC200E]: 'from_a_choice_and_places' is @pure, so it cannot initialize 's' on its first call
// CHECK: unkept_static_local.k:24:{{[0-9]+}}: error [SC200E]: 'from_a_choice_and_places' is @pure, so it cannot initialize 'a' on its first call
// CHECK: unkept_static_local.k:25:{{[0-9]+}}: error [SC200E]: 'from_a_choice_and_places' is @pure, so it cannot initialize 'e' on its first call
