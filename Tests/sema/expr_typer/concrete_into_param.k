// A generic body is checked once, against its bounds (generics.mdx). No
// bound converts a concrete value into its parameter, so an `i32` where an
// `A` is expected is refused at the definition, for an unbounded and a
// bounded parameter alike, and never left to the instances (where `A` is
// `i32` it would work, and where it is `string` it would fail late). A
// constructor requirement is called as `A(b)`; see
// concrete_into_param_ok.k for the forms that stay accepted.

interface FromI32 {
    fn FromI32(self, v: i32)
}

// --- unbounded -----------------------------------------------------------------

fn <A> ret(b: i32) -> A {
    return b
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:12: error [SC028E]: cannot convert 'i32' to 'A'; no bound of 'A' converts a value to it, construct it with 'A(...)' through a bound's constructor requirement
// DIAG-NEXT: concrete_into_param.k:[[@LINE-4]]:5: note [R051N]: 'A' is declared with no bound

fn <A> ret_literal() -> A {
    return 3
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:12: error [SC028E]: cannot convert 'i32' to 'A'

fn <A> init(b: i32) {
    var x: A = b
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:16: error [SC028E]: cannot convert 'i32' to 'A'

fn <A> assign(p: *A, b: i32) {
    *p = b
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:10: error [SC028E]: cannot convert 'i32' to 'A'

fn <A> take(x: A) { }

fn <A> pass(b: i32) {
    take<A>(b)
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:13: error [SC028E]: cannot convert 'i32' to 'A'

fn <A> pass_literal() {
    take<A>(7)
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:13: error [SC028E]: cannot convert 'i32' to 'A'

class <T> Cell {
    pub var v: T = 0

    fn put(self, x: T) { }

    fn fill(self) {
        self.put(5)
    }
}
// DIAG: concrete_into_param.k:[[@LINE-8]]:20: error [SC028E]: cannot convert 'i32' to 'T'
// DIAG: concrete_into_param.k:[[@LINE-4]]:18: error [SC028E]: cannot convert 'i32' to 'T'

// --- bounded: a bound grants calls, never a conversion into its parameter -------

fn <A impl FromI32> ret_bounded(b: i32) -> A {
    return b
}
// DIAG: concrete_into_param.k:[[@LINE-2]]:12: error [SC028E]: cannot convert 'i32' to 'A'; no bound of 'A' converts a value to it, construct it with 'A(...)' through a bound's constructor requirement
// DIAG-NEXT: concrete_into_param.k:[[@LINE-4]]:5: note [I900N]: 'A' is declared here; its bounds are all the body knows of it

fn main() -> i32 {
    return 0
}

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
