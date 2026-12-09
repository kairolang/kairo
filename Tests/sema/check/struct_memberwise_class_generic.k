// The memberwise `==` of a generic struct is checked against its
// parameter's bounds like any generic body: a field of an unbounded `T` is
// R051E at the field, and `T impl Eq` makes it whole. A class gets no
// memberwise member: its `impl Eq` with no `op ==` is still SC162E.

struct <T> Open impl Eq {
    var v: T
}

struct <T impl Eq> Bounded impl Eq {
    var v: T
}

class Cls impl Eq {
    pub var v: i32
}

fn same(a: Bounded<i32>, b: Bounded<i32>) -> bool {
    return a == b
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: struct_memberwise_class_generic.k:7:9: error [R051E]: '==' on 'T' needs a bound that declares 'op =='
// CHECK-DAG: struct_memberwise_class_generic.k:14:16: error [SC162E]: 'Cls' declares 'impl Eq' but does not conform to it: it has no 'op ==' with the requirement's signature
