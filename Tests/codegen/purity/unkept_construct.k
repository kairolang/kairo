// A value is built by a constructor that no call shows. That is an error in a
// function that promised `const` or `@pure`, and so is the call of an
// unpromised function that does it.

import self::inputs::unkept::construct::*

@pure
@no_inline
fn written() -> i32 {
    var r: R
    return r.v
}

@pure
@no_inline
fn in_a_field() -> i32 {
    var h: Holder
    return h.r.v
}

@pure
@no_inline
fn in_an_array() -> i32 {
    var r: [R; 2]
    return r[1].v
}

@pure
@no_inline
fn in_a_tuple() -> i32 {
    var t: (R, i32)
    return t.0.v
}

@pure
@no_inline
fn in_a_base() -> i32 {
    var d: Derived
    return d.z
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
// CHECK: unkept_construct.k:10:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot call 'R'
// CHECK: construct.k:9:{{[0-9]+}}: note{{.*}}: the constructor is declared here; an 'eval fn' constructor may run in 'written'
// CHECK: unkept_construct.k:17:{{[0-9]+}}: error [SC200E]: 'in_a_field' is @pure, so it cannot call 'R'
// CHECK: unkept_construct.k:24:{{[0-9]+}}: error [SC200E]: 'in_an_array' is @pure, so it cannot call 'R'
// CHECK: unkept_construct.k:31:{{[0-9]+}}: error [SC200E]: 'in_a_tuple' is @pure, so it cannot call 'R'
// CHECK: unkept_construct.k:38:{{[0-9]+}}: error [SC200E]: 'in_a_base' is @pure, so it cannot call 'Base'
// CHECK: unkept_construct.k:45:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
