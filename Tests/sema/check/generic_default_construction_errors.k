// `var x: T` with no initializer builds a T from nothing, so a generic body
// needs a constructor taking no arguments in one of T's bounds, as `T()` and
// `T {}` do; the built-in `Default` declares a static, not a constructor. An
// associated type is built the same way through its own bounds. A parameter
// a test of it guards, a `: type` parameter, a binder, and a type that holds
// a T without being one (`T?`, `[T]`, `*T?`) are not this error.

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
// CHECK: generic_default_construction_errors.k:31:9: error [R051E]: 'x' is declared without an initializer, which builds a 'T' and needs a bound that declares a constructor taking no arguments
// CHECK: generic_default_construction_errors.k:36:9: error [R025E]: 'x' is declared without an initializer, which builds a 'T' and needs a bound that declares a constructor taking no arguments; none of the bounds of 'T' does
// CHECK: generic_default_construction_errors.k:41:9: error [R025E]: 'x' is declared without an initializer, which builds a 'T' and needs a bound that declares a constructor taking no arguments; none of the bounds of 'T' does
// CHECK: generic_default_construction_errors.k:46:9: error [R025E]: 'x' is declared without an initializer, which builds a 'T' and needs a bound that declares a constructor taking no arguments; none of the bounds of 'T' does
// CHECK: generic_default_construction_errors.k:51:9: error [R051E]: 'x' is declared without an initializer, which builds a 'T' and needs a bound that declares a constructor taking no arguments
// CHECK: generic_default_construction_errors.k:57:9: error [SC251E]: cannot construct 'T::Node': no bound of associated type 'Node' requires a constructor taking no arguments
