// A forwarded bound a bounded `T` lacks names how a second bound is written.

interface Named {
    fn name(const self) -> i32
}

interface Other {
    fn other(const self) -> i32
}

fn <T impl Named> one(x: T) -> i32 = x.name()

fn <T impl Other> two(x: T) -> i32 = one(x)

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: second_bound_form_named.k:13:38: error [R025E]: 'one' needs 'T' to implement 'Named'; none of the bounds of 'T' does
// CHECK: second_bound_form_named.k:13:5: note [I900N]: 'T' is declared here; bound it 'impl Named' too, or by an interface that derives it (a second bound is written 'requires T impl Named')
