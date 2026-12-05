// A `(`-led generic argument that parses as a type stays a type, and its
// own errors are reported: a grouping missing its `)` is S055E, not a
// value expression.

class <T> Box {
    var v: T
}

fn main() -> i32 {
    var s: Box<(i32>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_paren_type_arg_missing_rparen.k:10:16: error [S055E]: expected ')' after type in grouping expression
