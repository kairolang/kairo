// A literal never takes a checked type parameter: a generic body is checked
// once, against its bounds, and no bound gives a literal a type in U. So the
// literal is refused at the definition whether it reaches U directly (a
// return, an initializer) or through a callee's T that another argument
// bound to U. A literal still takes a concrete parameter, and a T another
// argument bound to a concrete type.

interface Num {
    fn twice(self) -> Self
}

fn <T> add(a: T, b: T) -> T {
    return a
}

// --- through deduction: T := U from `u` ----------------------------------------

fn <U> g(u: U) -> U {
    return add(u, 2)
}
// DIAG: literal_into_checked_param.k:[[@LINE-2]]:19: error [SC028E]: cannot convert 'i32' to 'U'; no bound of 'U' converts a value to it, construct it with 'U(...)' through a bound's constructor requirement
// DIAG-NEXT: literal_into_checked_param.k:[[@LINE-4]]:5: note [R051N]: 'U' is declared with no bound

fn <U impl Num> g_bounded(u: U) -> U {
    return add(u, 2)
}
// DIAG: literal_into_checked_param.k:[[@LINE-2]]:19: error [SC028E]: cannot convert 'i32' to 'U'
// DIAG-NEXT: literal_into_checked_param.k:[[@LINE-4]]:5: note [I900N]: 'U' is declared here; its bounds are all the body knows of it

// --- directly -------------------------------------------------------------------

fn <U> h(u: U) -> U {
    var r: U = 0
    return r
}
// DIAG: literal_into_checked_param.k:[[@LINE-3]]:16: error [SC028E]: cannot convert 'i32' to 'U'

fn <U> k(u: U) -> U {
    return 7
}
// DIAG: literal_into_checked_param.k:[[@LINE-2]]:12: error [SC028E]: cannot convert 'i32' to 'U'

// --- still accepted -------------------------------------------------------------

fn wide(a: i64) -> i64 {
    return a
}

// A concrete parameter takes the literal inside a generic body too.
fn <U> concrete_param(u: U) -> i64 {
    return wide(5)
}

fn <T> pick(a: T, b: T) -> T {
    return a
}

fn <T> pick(a: T, b: i64) -> T {
    return a
}

// The overload whose parameter takes the literal wins; the one that would
// need the literal as U is no competition.
fn <U> overload_takes_literal(u: U) -> U {
    return pick(u, 2)
}

fn main() -> i32 {
    // T := i64 from `x`; the literal takes it.
    var x: i64 = 40
    var y      = add(x, 2)
    return (y - 42) as i32
}

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
