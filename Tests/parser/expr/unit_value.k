// `()` is the unit value, the one value of `void`, and only in an expression
// position. The type is spelled `void`: `()` as a type is an error, and the
// keyword `void` is not an expression.

fn main() -> i32 {
    var a = ()
    var b: void = ()
    var t: () = ()
    var v = void
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: unit_value.k:8:12: error [S055E]: empty tuple types are not allowed, did you mean 'void'?
// CHECK: unit_value.k:9:13: error [S052E]: expected expression, found 'void'
