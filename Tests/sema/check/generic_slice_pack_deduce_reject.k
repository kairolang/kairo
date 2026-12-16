// `...xs: T` with T a plain generic parameter deduces T from the elements, so
// a call with no element has nothing to deduce it from, and elements of two
// types cannot all be T.

fn <T> count(...xs: T) -> usize {
    return xs.size()
}

fn main() -> i32 {
    var a:    i32 = 1
    var s         = "x"
    var none      = count()
    var mixed     = count(a, s)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: generic_slice_pack_deduce_reject.k:12:21: error [SC063E]: no matching overload for call to 'count'
// CHECK: note [I900N]: candidate not viable: could not deduce every generic parameter from the arguments
// CHECK: generic_slice_pack_deduce_reject.k:13:21: error [SC063E]: no matching overload for call to 'count'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'string' to parameter 'xs'
