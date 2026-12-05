// `==` and `!=` on two vectors or two slices whose element is a type
// parameter are the slice's operators, declared by an `extend <T impl Eq>`
// block: a body whose element has no bound granting `Eq` is refused at the
// operator, as a fixed array's view is. An element bounded by an interface
// without `op ==` is refused the same way.

interface Named {
    fn name(const self) -> string
}

fn <E> vec_same(const a: [E], const b: [E]) -> bool {
    return a == b
}

fn <E> vec_differ(const a: [E], const b: [E]) -> bool {
    return a != b
}

fn <E> slice_same(const a: [E;], const b: [E;]) -> bool {
    return a == b
}

fn <E impl Named> named_same(const a: [E;], const b: [E;]) -> bool {
    return a == b
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: generic_slice_ops_unbounded.k:12:12: error [R051E]: 'op ==' needs 'E' to implement 'Eq'
// CHECK: note [R051N]: 'E' is declared with no bound
// CHECK: generic_slice_ops_unbounded.k:16:12: error [R051E]: 'op ==' needs 'E' to implement 'Eq'
// CHECK: note [R051N]: 'E' is declared with no bound
// CHECK: generic_slice_ops_unbounded.k:20:12: error [R051E]: 'op ==' needs 'E' to implement 'Eq'
// CHECK: note [R051N]: 'E' is declared with no bound
// CHECK: generic_slice_ops_unbounded.k:24:12: error [R025E]: 'op ==' needs 'E' to implement 'Eq'; none of the bounds of 'E' does
