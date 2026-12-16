// `==` on a tuple compares its elements, so an element typed by a generic
// body's parameter needs a bound that grants Eq there, nested tuples included.
// An element that only an instance makes concrete is checked at the instance.

interface Named {
    fn name(const self) -> i32
}

fn <E> open(const a: (E, i32), const b: (E, i32)) -> bool {
    return a == b
}

fn <E impl Named> other(const a: (i32, (E, i32)), const b: (i32, (E, i32))) -> bool {
    return a != b
}

fn <E impl Ord> granted(const a: (E, i32), const b: (E, i32)) -> bool {
    return a == b
}

struct <T> Box {
    var v: T
}

fn <E impl Eq> boxed(const a: (Box<E>, i32), const b: (Box<E>, i32)) -> bool {
    return a == b
}

fn main() -> i32 {
    var x = (Box<i32> { v: 1 }, 1)
    return if (granted((1, 2), (1, 2)) && boxed(x, x)) => (0) else => 1
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: tuple_eq_generic_bound.k:10:12: error [R051E]: '==' on '(E, i32)' compares its elements, and 'E' needs a bound that grants 'Eq'
// CHECK-DAG: tuple_eq_generic_bound.k:14:12: error [R025E]: '!=' on '(i32, (E, i32))' compares its elements, and 'E' needs a bound that grants 'Eq'; none of the bounds of 'E' does
// CHECK-DAG: tuple_eq_generic_bound.k:31:43: error [SC162E]: {{.*}}does not conform to 'Eq'
