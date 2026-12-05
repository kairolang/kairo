// A literal ranked against a T another argument deduced must fit that type,
// and the reason names it: `second(b, 300)` with a `u8` misses a `u8`, not a
// `T`. A literal of the wrong kind for the bound type is no match either.

fn <T> second(a: T, b: T) -> T {
    return b
}

fn main() -> i32 {
    var b: u8 = 9
    var x     = second(b, 300)
    var s     = "a"
    var y     = second(s, 1)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: deduce_literal_follows_typed_arg_reject.k:11:13: error [SC063E]: no matching overload for call to 'second'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 'b' of type 'u8'
// CHECK: deduce_literal_follows_typed_arg_reject.k:13:13: error [SC063E]: no matching overload for call to 'second'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '<literal>' to parameter 'b' of type 'string'
