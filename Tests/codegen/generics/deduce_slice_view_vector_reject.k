// A vector deduces a generic slice parameter only through a view it has: a
// const vector views only as `[const T;]`, so `[T;]` never deduces a const
// T from it; the element still has to agree with every other argument; and
// an `@inout` slice binds the argument itself, which a view is not.

fn <T> first(s: [T;]) -> T {
    return s[0]
}

fn <T> both(a: [const T;], b: [const T;]) -> usize {
    return a.size() + b.size()
}

fn <T> grow(@inout s: [T;]) -> usize {
    return s.size()
}

fn main() {
    const cv: [i32] = [5, 6, 7]
    var   x:  [f64] = [1.0, 2.0]
    var   y:  [i32] = [1, 2]
    var   f         = first(cv)
    var   n         = both(x, y)
    var   k         = grow(&y)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: deduce_slice_view_vector_reject.k:22:23: error [SC063E]: no matching overload for call to 'first'
// CHECK: deduce_slice_view_vector_reject.k:23:23: error [SC063E]: no matching overload for call to 'both'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '[i32]' to parameter 'b' of type '[const T;]'
// CHECK: deduce_slice_view_vector_reject.k:24:23: error [SC063E]: no matching overload for call to 'grow'
