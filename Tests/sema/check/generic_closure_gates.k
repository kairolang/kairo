// What a generic closure (closures.mdx, Generic Closures) compiles as: the
// initializer of a local `var` or `const` with no written type, called by
// its name in the body that declares it, its parameters unbounded types,
// in a function that is not generic. Every other form is SC116E. A call
// that leaves a parameter undeduced is SC063E, and one that writes more
// generic arguments than the closure declares is R032E.

interface Shape {
    fn area(const self) -> i32
}

fn apply(f: fn(i32) -> i32) -> i32 {
    return f(1)
}

fn passed() -> i32 {
    return apply(fn <T>(x: T) -> T { return x })
}

fn typed() -> i32 {
    var f: fn(i32) -> i32 = fn <T>(x: T) -> T { return x }
    return f(2)
}

fn copied() -> i32 {
    var f = fn <T>(x: T) -> T { return x }
    var g = f
    return 0
}

fn bounded() -> i32 {
    var f = fn <T impl Shape>(x: T) -> i32 { return 0 }
    return 0
}

fn <U> outer(u: U) -> U {
    var f = fn <T>(x: T) -> T { return x }
    return f(u)
}

fn nested() -> i32 {
    var f = fn <T>(x: T) -> T { return x }
    var g = fn () -> i32 { return f(3) }
    return g()
}

fn undeduced() -> i32 {
    var make = fn <T>() -> i32 { return 0 }
    return make()
}

fn too_many() -> i32 {
    var f = fn <T>(x: T) -> T { return x }
    return f<i32, bool>(4)
}

fn main() -> i32 {
    var f = fn <T>(x: T) -> T { return x }
    return f(5) + f<i32>(6)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: generic_closure_gates.k:17:18: error [SC116E]: a generic closure that is not the initializer of a local 'var' or 'const' is not yet supported
// CHECK-DAG: generic_closure_gates.k:21:29: error [SC116E]: a generic closure that is not the initializer of a local 'var' or 'const' is not yet supported
// CHECK-DAG: generic_closure_gates.k:27:13: error [SC116E]: using the generic closure 'f' other than by calling it ('f(...)') is not yet supported
// CHECK-DAG: generic_closure_gates.k:32:17: error [SC116E]: a bound on a generic closure's parameter is not yet supported
// CHECK-DAG: generic_closure_gates.k:37:13: error [SC116E]: a generic closure inside a generic declaration is not yet supported
// CHECK-DAG: generic_closure_gates.k:38:12: error [SC116E]: a call of generic closure 'f' with an argument of a generic parameter's type is not yet supported
// CHECK-DAG: generic_closure_gates.k:43:35: error [SC116E]: calling the generic closure 'f' inside another closure is not yet supported
// CHECK-DAG: generic_closure_gates.k:49:12: error [SC063E]: cannot call 'make': its generic parameter 'T' is not deduced from the arguments
// CHECK-DAG: generic_closure_gates.k:48:20: note [{{.*}}]: 'T' is declared here
// CHECK-DAG: generic_closure_gates.k:54:12: error [R032E]: 'f' takes at most 1 generic argument(s), but 2 were given
// CHECK-NOT: generic_closure_gates.k:{{5[89]}}:{{[0-9]+}}: error
