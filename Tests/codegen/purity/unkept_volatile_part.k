// A read of a part of a volatile object is a read of volatile memory, as is
// one of a volatile parameter and one through a pointer to a volatile. That is
// an error in a function that promised `const` or `@pure`, and so is the call
// of an unpromised function that does it.

import self::inputs::unkept::volatile_part::*

@pure
@no_inline
fn written(d: *Dev) -> i32 {
    return d->regs.st
}

@pure
@no_inline
fn of_a_parameter(x: volatile i32) -> i32 {
    return x
}

@pure
@no_inline
fn behind_a_pointer(p: *volatile Regs) -> i32 {
    return p->st
}

@pure
@no_inline
fn through_plain(d: *Dev) -> i32 {
    return plain(d)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_volatile_part.k:11:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot read the volatile field 'regs'
// CHECK: unkept_volatile_part.k:17:{{[0-9]+}}: error [SC200E]: 'of_a_parameter' is @pure, so it cannot read the volatile 'x'
// CHECK: unkept_volatile_part.k:23:{{[0-9]+}}: error [SC200E]: 'behind_a_pointer' is @pure, so it cannot read volatile memory through a pointer
// CHECK: unkept_volatile_part.k:29:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
