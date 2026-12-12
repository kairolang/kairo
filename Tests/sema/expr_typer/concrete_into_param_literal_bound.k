// A literal never takes a checked type parameter of the body being typed,
// however the callee's `T` came to be that parameter: deduced from another
// argument (`add(u, 2)`), written as an explicit argument (`take<A>(a, 7)`,
// the literal first or last), or bound to itself by a self-recursive call.
// Each is the literal refused at the parameter (SC028E, note at it), never
// "no matching overload" naming the callee's `T`. An overload that takes
// the literal as it is still wins.

fn <T> add(a: T, b: T) -> T {
    return a
}

fn <T> take3(a: T, b: T, c: T) -> T {
    return a
}

fn <U> deduced(u: U) -> U {
    return add(u, 2)
}

// CHECK: concrete_into_param_literal_bound.k:[[@LINE-3]]:19: error [SC028E]: cannot convert 'i32' to 'U'; no bound of 'U' converts a value to it, construct it with 'U(...)' through a bound's constructor requirement
// CHECK-NEXT: concrete_into_param_literal_bound.k:[[@LINE-5]]:5: note [R051N]: 'U' is declared with no bound

fn <A> explicit_last(a: A) -> A {
    return add<A>(a, 7)
}

// CHECK: concrete_into_param_literal_bound.k:[[@LINE-3]]:22: error [SC028E]: cannot convert 'i32' to 'A'; no bound of 'A' converts a value to it, construct it with 'A(...)' through a bound's constructor requirement
// CHECK-NEXT: concrete_into_param_literal_bound.k:[[@LINE-5]]:5: note [R051N]: 'A' is declared with no bound

fn <A> explicit_first(a: A) -> A {
    return add<A>(7, a)
}

// CHECK: concrete_into_param_literal_bound.k:[[@LINE-3]]:19: error [SC028E]: cannot convert 'i32' to 'A'

fn <A> explicit_third(a: A) -> A {
    return take3<A>(a, a, 7)
}

// CHECK: concrete_into_param_literal_bound.k:[[@LINE-3]]:27: error [SC028E]: cannot convert 'i32' to 'A'

fn <T> rec(x: T, y: T, n: i32) -> T {
    if n == 0 {
        return x
    }

    return rec(x, 7, n - 1)
}

// CHECK: concrete_into_param_literal_bound.k:[[@LINE-3]]:19: error [SC028E]: cannot convert 'i32' to 'T'
// CHECK-NEXT: concrete_into_param_literal_bound.k:[[@LINE-9]]:5: note [R051N]: 'T' is declared with no bound

fn <T> pick(a: T, b: T) -> i32 {
    return 1
}

fn <T> pick(a: T, b: i32) -> i32 {
    return 2
}

fn <A> overload_takes_it(a: A) -> i32 {
    return pick<A>(a, 7) + pick(a, 7)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
