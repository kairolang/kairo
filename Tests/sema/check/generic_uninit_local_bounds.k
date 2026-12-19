// `var x: T` with no initializer is built from nothing only when a bound of T
// declares a constructor taking no arguments. Without one it is delayed
// initialization, and a local nothing assigns or names is warned at its
// declaration. A nullable, a bounded T and an `eval if` branch that an
// instance selects are not.

interface Defaultable {
    fn Defaultable(self)
}

interface Named {
    fn name(self) -> i32
}

fn <T> unbounded() {
    var x: T
}

fn <T impl Named> bounded_without_ctor() {
    var y: T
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
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_uninit_local_bounds.k:16:9: warning [SC001W]: 'x' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_uninit_local_bounds.k:20:9: warning [SC001W]: 'y' is declared without an initializer, and nothing assigns or uses it
