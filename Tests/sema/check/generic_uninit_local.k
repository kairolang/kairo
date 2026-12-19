// `var x: T` with no initializer in a generic body, where no bound of T
// declares a constructor requirement `fn Foo(self)` (interfaces.mdx, Generic
// Bodies), is delayed initialization: the declaration is accepted and a read
// before an assignment is SC179E. With such a bound T is built from nothing.

interface Defaultable {
    fn Defaultable(self)
}

fn <T impl Defaultable> fine() -> T {
    var x: T
    return x
}

fn <T> bad() -> T {
    var x: T
// CHECK: generic_uninit_local.k:[[@LINE+1]]:{{[0-9]+}}: error [SC179E]: 'x' is used before it is initialized
    return x
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
