// `var x: T` with no initializer is built from nothing only when a bound of T
// declares a constructor taking no arguments, as `T()` and `T {}` need; the
// built-in `Default` declares a static, not a constructor. Without one it is
// delayed initialization, an associated type included, and a local nothing
// assigns or names is warned. A parameter a test of it guards, a `: type`
// parameter, a binder and a type that holds a T (`T?`, `[T]`, `*T?`) are not.

interface Make {
    fn Make(self)
}

interface Named {
    fn name(const self) -> i32
}

interface Bare {
    type Node
    fn first(const self) -> i32
}

interface Built {
    type Node impl Make
    fn first(const self) -> i32
}

class Base {
    pub fn Base(self) { }
}

fn <T> unbounded(y: T) -> T {
    var x: T
    return y
}

fn <T impl Named> other(y: T) -> T {
    var x: T
    return y
}

fn <T impl Default> dflt(y: T) -> T {
    var x: T
    return y
}

fn <T derives Base> derived(y: T) -> T {
    var x: T
    return y
}

fn <T> assigned_later(y: T) -> T {
    var x: T
    x = y
    return x
}

fn <T impl Bare> assoc(y: T) {
    var n: T::Node
}

fn <T impl Make> ok_make(y: T) -> T {
    var x: T
    return x
}

fn <T impl Built> ok_assoc(y: T) {
    var n: T::Node
}

fn <T> ok_guarded(y: T) -> i32 {
    eval if T impl Make {
        var x: T
        return 1
    }

    return 0
}

fn <T> ok_initialized(y: T) -> T {
    var x: T = y
    return x
}

fn <T> ok_holders(y: T) {
    var a: T?
    var b: [T]
    var c: *T?
}

fn <T> ok_binder(xs: [T]) {
    for x in xs {
        var _y = x
    }
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_default_construction_errors.k:31:9: warning [SC001W]: 'x' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_default_construction_errors.k:36:9: warning [SC001W]: 'x' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_default_construction_errors.k:41:9: warning [SC001W]: 'x' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_default_construction_errors.k:46:9: warning [SC001W]: 'x' is declared without an initializer, and nothing assigns or uses it
// CHECK: generic_default_construction_errors.k:57:9: warning [SC001W]: 'n' is declared without an initializer, and nothing assigns or uses it
