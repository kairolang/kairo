// An untyped float literal past f64's range takes a wider float, so it does
// not convert implicitly to f64; one past f128's range is f256. A literal
// that fits f64 stays f64. A generic T deduced from such a literal is the
// wider float too, and a list literal with no element type that mixes it with
// a literal that fits f64 has no common element type. x86_64 only: its targets
// have f80 or f128, others may type 1e400 as f256.

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var a = 1e400
    var b: f64 = a
    var c = 1e5000
    var d: f128 = c
    var e = 1e300
    var f: f64 = e
    var g = id(1e400)
    var h: f64 = g
    var i = [1.0, 1e400]
    return 0
}

// --- lit wiring ---
// REQUIRES: host-x86_64
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: float_literal_untyped_wide_reject.k:14:18: error [SC028E]: cannot convert '{{f80|f128}}' to 'f64'
// CHECK: float_literal_untyped_wide_reject.k:16:19: error [SC028E]: cannot convert 'f256' to 'f128'
// CHECK: float_literal_untyped_wide_reject.k:20:18: error [SC028E]: cannot convert '{{f80|f128}}' to 'f64'
// CHECK: float_literal_untyped_wide_reject.k:21:19: error [SC077E]: list element of type '{{f80|f128}}' does not match the earlier element type 'f64'
