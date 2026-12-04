// A `[const T;]` argument never reaches a generic `[T;]` parameter by
// dropping the const: adding const is a conversion, removing it is not. A
// `[const u64;]` deduces its element as written, so it cannot agree with a
// `u64` taken by the same T, and with T written as `u64` it does not
// convert at all.

fn <T> fill(s: [T;], v: T) {
    for var i: usize = 0; i < s.size(); ++i {
        s[i] = v
    }
}

fn main() {
    var v:  [u64]        = [1, 2]
    var cs: [const u64;] = v
    var x:  u64          = 9
    fill(cs, x)
    fill<u64>(cs, x)
    var ms: [u64;] = v
    fill(ms, x)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: deduce_slice_const_not_dropped.k:17:5: error [SC063E]: no matching overload for call to 'fill'
// CHECK: deduce_slice_const_not_dropped.k:18:5: error [SC063E]: no matching overload for call to 'fill'
