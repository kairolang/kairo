// `==`, `!=` and `in` on a fixed array whose element is a type parameter
// are its slice view's operators, declared by an `extend <T impl Eq>`
// block: a body whose `T` has no bound granting `Eq` is refused at the
// operator, as a call to a generic needing `T impl Eq` is. A `T` bounded
// by an interface without `op ==` is refused the same way.

interface Named {
    fn name(const self) -> string
}

fn <T> same(const a: [T; 4], const b: [T; 4]) -> bool {
    return a == b
}

fn <T> differ(const a: [T; 4], const b: [T; 4]) -> bool {
    return a != b
}

fn <T> has(const a: [T; 4], const v: T) -> bool {
    return v in a
}

fn <T impl Named> named_same(const a: [T; 4], const b: [T; 4]) -> bool {
    return a == b
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: generic_array_ops_unbounded.k:12:12: error [R051E]: 'op ==' needs 'T' to implement 'Eq'
// CHECK: note [R051N]: 'T' is declared with no bound
// CHECK: generic_array_ops_unbounded.k:16:12: error [R051E]: 'op ==' needs 'T' to implement 'Eq'
// CHECK: note [R051N]: 'T' is declared with no bound
// CHECK: generic_array_ops_unbounded.k:20:12: error [R051E]: 'op in' needs 'T' to implement 'Eq'
// CHECK: note [R051N]: 'T' is declared with no bound
// CHECK: generic_array_ops_unbounded.k:24:12: error [R025E]: 'op ==' needs 'T' to implement 'Eq'; none of the bounds of 'T' does
