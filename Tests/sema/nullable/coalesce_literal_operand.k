// The right side of `??` is the left's underlying type (nullables.mdx, Null
// coalescing): an untyped literal takes that type when it fits it, and has
// no common type with the left when it does not. An integer literal that
// does not fit is the literal error.

fn int_fits(a: i32?) -> i32 { return a ?? 1 }
fn float_fits(a: f32?) -> f32 { return a ?? 0.212 }
fn int_into_float(a: f64?) -> f64 { return a ?? 3 }
fn typed_right(a: i32?, b: i64) -> i64 { return a ?? b }

fn float_into_int(a: i32?) -> f64 {
    var v = a ?? 1.5
    return v
}

fn too_big(a: i8?) -> i32 {
    var v = a ?? 300
    return v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='warning ['
// CHECK: coalesce_literal_operand.k:12:{{[0-9]+}}: error [SC033E]: '??' operands 'i32?' and 'f64' have no common type
// CHECK: coalesce_literal_operand.k:17:{{[0-9]+}}: error [SC075E]: literal '300' does not fit in 'i8'
