// The conversion a field's initializer makes through an `@implicit op as` runs
// where the record is built, so a function that promised `@pure` and builds a
// record of another file breaks the promise by it. The same holds for the
// initializer of a `thread` variable.

import self::inputs::default_conversion::*

@pure
@no_inline
fn braces() -> i32 {
    return Braces {}.w
}

@pure
@no_inline
fn called() -> i32 {
    return Called {}.w
}

@pure
@no_inline
fn argument() -> i32 {
    return Argument {}.w
}

@pure
@no_inline
fn element() -> i32 {
    return Element {}.w
}

@pure
@no_inline
fn nested() -> i32 {
    return Nested {}.w
}

@pure
@no_inline
fn inherits() -> i32 {
    var made: Inherits
    return made.w
}

@pure
@no_inline
fn payload() -> i32 {
    return Payload {}.w
}

@pure
@no_inline
fn of_a_static() -> i32 {
    static made: Braces = Braces {}
    return made.w
}

@pure
@no_inline
fn of_a_thread() -> i32 {
    return per_thread
}

@pure
@no_inline
fn kept() -> i32 {
    return Kept {}.w
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: unkept_default_conversion.k:11:{{[0-9]+}}: error [SC200E]: 'braces' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:17:{{[0-9]+}}: error [SC200E]: 'called' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:23:{{[0-9]+}}: error [SC200E]: 'argument' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:29:{{[0-9]+}}: error [SC200E]: 'element' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:35:{{[0-9]+}}: error [SC200E]: 'nested' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:41:{{[0-9]+}}: error [SC200E]: 'inherits' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:48:{{[0-9]+}}: error [SC200E]: 'payload' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:54:{{[0-9]+}}: error [SC200E]: 'of_a_static' is @pure, so it cannot initialize 'made'
// CHECK: unkept_default_conversion.k:54:{{[0-9]+}}: error [SC200E]: 'of_a_static' is @pure, so it cannot call 'op as'
// CHECK: unkept_default_conversion.k:61:{{[0-9]+}}: error [SC200E]: 'of_a_thread' is @pure, so it cannot use the 'thread' variable 'per_thread'
