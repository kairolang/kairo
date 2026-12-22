// Braces on a struct that leaves a field unset go through its memberwise
// constructor, as braces on a struct with a constructor do. An array field
// whose length is a value parameter has no element count there, so they are
// refused, in a generic body and at written arguments alike. The same record
// built field by field is accepted.

struct <eval N: usize> Span {
    var owner: *i32
    var cells: [i32; N]
}

fn <eval N: usize> generic(v: *i32, c: *[i32; N]) -> i32 {
    var s: Span<N> = Span<N>{ owner: v, cells: [1, 2] }
    return *s.owner + (*c)[0]
}

fn main() -> i32 {
    var v = 5
    var s: Span<2> = Span<2>{ owner: &v, cells: [1, 2] }
    var t: Span<2>
    t.owner = &v
    var c: [i32; 2] = [3, 4]
    return generic(&v, &c) + *s.owner + *t.owner
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :13:{{[0-9]+}}: error [SC116E]: braces on 'Span', which leaves a field unset and has an array field sized by a value parameter, are not yet supported
// CHECK-DAG: :19:{{[0-9]+}}: error [SC116E]: braces on 'Span', which leaves a field unset and has an array field sized by a value parameter, are not yet supported
