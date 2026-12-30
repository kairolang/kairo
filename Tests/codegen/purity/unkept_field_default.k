// The initializer of a field that a construction leaves out runs with it. That
// is an error in a function that promised `const` or `@pure`, and so is the
// call of an unpromised function that does it.

import self::inputs::unkept::field_default::*

@pure
@no_inline
fn written() -> i32 {
    var d = D { y: 1 }
    return d.x
}

@pure
@no_inline
fn by_a_call() -> i32 {
    var d = D()
    return d.x
}

@pure
@no_inline
fn in_a_field() -> i32 {
    return Outer {}.d.x
}

@no_inline
fn of_a_global() const -> i32 {
    return Level {}.v
}

@pure
@no_inline
fn through_plain() -> i32 {
    return plain()
}

@pure
@no_inline
fn of_an_unwrap() -> i32 {
    return Must {}.v
}

@pure
@no_inline
fn of_a_cast_unwrap() -> bool {
    return Tinted {}.h == Hue::Green
}

@pure
@no_inline
fn of_a_downcast() -> i32 {
    return Narrowed {}.d->v
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_field_default.k:10:{{[0-9]+}}: error [SC200E]: 'written' is @pure, so it cannot call 'next'
// CHECK: note{{.*}}: the initializer of field 'x' runs here and does it
// CHECK: unkept_field_default.k:17:{{[0-9]+}}: error [SC200E]: 'by_a_call' is @pure, so it cannot call 'next'
// CHECK: unkept_field_default.k:24:{{[0-9]+}}: error [SC200E]: 'in_a_field' is @pure, so it cannot call 'next'
// CHECK: unkept_field_default.k:29:{{[0-9]+}}: error [SC200E]: 'of_a_global' is const, so it cannot read the global 'level'
// CHECK: unkept_field_default.k:35:{{[0-9]+}}: error [SC200E]: 'through_plain' is @pure, so it cannot call 'plain'
// CHECK: unkept_field_default.k:41:{{[0-9]+}}: error [SC200E]: 'of_an_unwrap' is @pure, so it cannot unwrap with '!'
// CHECK: unkept_field_default.k:47:{{[0-9]+}}: error [SC200E]: 'of_a_cast_unwrap' is @pure, so it cannot unwrap with '!'
// CHECK: unkept_field_default.k:53:{{[0-9]+}}: error [SC200E]: 'of_a_downcast' is @pure, so it cannot make an asserting downcast
