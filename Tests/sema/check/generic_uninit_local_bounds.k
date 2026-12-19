// `var x: T` with no initializer builds a T, so a bound of T must declare a
// constructor taking no arguments: R051E when T has no bound, R025E when its
// bounds declare none. A nullable, a bounded T and an `eval if` branch
// that an instance selects are fine.

interface Defaultable {
    fn Defaultable(self)
}

interface Named {
    fn name(self) -> i32
}

fn <T> unbounded() {
    var x: T
// CHECK: generic_uninit_local_bounds.k:[[@LINE-1]]:9: error [R051E]: 'x' is declared without an initializer
}

fn <T impl Named> bounded_without_ctor() {
    var y: T
// CHECK: generic_uninit_local_bounds.k:[[@LINE-1]]:9: error [R025E]: 'y' is declared without an initializer
}

fn <T> nullable_ok() {
    var z: T?
}

fn <T impl Defaultable> bounded_ok() {
    var w: T
}

fn <T> guarded_ok() {
    eval if __builtin_is_default_constructible<T>() {
        var v: T
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
