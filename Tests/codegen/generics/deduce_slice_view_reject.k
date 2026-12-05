// Deducing a generic slice parameter through a view of the argument holds
// only for the argument itself, passed by value: the element still has to
// agree with every other argument, a pointer to an array is no pointer to a
// slice, and an `@inout` slice binds the argument, which a view is not. A
// const array views only as `[const T;]`: `[T;]` never deduces a const T
// from it.

fn <T> both(a: [const T;], b: [const T;]) -> usize {
    return a.size() + b.size()
}

fn <T> via_ptr(p: *[const T;]) -> usize {
    return 0
}

fn <T> grow(@inout s: [T;]) -> usize {
    return s.size()
}

fn <T> first(s: [T;]) -> T {
    return s[0]
}

fn main() {
    var x: [f64; 4] = [1.0, 2.0, 3.0, 4.0]
    var y: [i32; 2] = [1, 2]
    const c: [i32; 3] = [5, 6, 7]
    var n = both(x, y)
    var m = via_ptr(&x)
    var k = grow(&x)
    var f = first(c)
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: deduce_slice_view_reject.k:28:13: error [SC063E]: no matching overload for call to 'both'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type '[i32; 2]' to parameter 'b' of type '[const T;]'
// CHECK: deduce_slice_view_reject.k:29:13: error [SC063E]: no matching overload for call to 'via_ptr'
// CHECK: deduce_slice_view_reject.k:30:13: error [SC063E]: no matching overload for call to 'grow'
// CHECK: deduce_slice_view_reject.k:31:13: error [SC063E]: no matching overload for call to 'first'
