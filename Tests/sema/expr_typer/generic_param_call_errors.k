// A value of a generic parameter is called only through a bound that declares
// `op ()`, as any use of it is (generics.mdx, "Generic Bodies"): the body is
// checked once, against its bounds, and not per instance. No bound at all is
// R051E, bounds that none declares it is R025E, and a bound that does declare
// it is a call through the bound, which is not supported yet (SC116E) instead
// of a claim that the value is not callable. A parameter of a `fn` type
// calls, written or inferred.

interface Named {
    fn name(const self) -> i32
}

interface Caller {
    fn op () (const self, x: i32) -> i32
}

fn <F> unbounded(f: F, x: i32) -> i32 {
    return f(x)
}

fn <F> unbounded_no_args(f: F) -> i32 {
    return f()
}

fn <F impl Named> bounded_without_call(f: F, x: i32) -> i32 {
    return f(x)
}

fn <F impl Caller> through_bound(f: F, x: i32) -> i32 {
    return f(x)
}

fn <T> apply(f: fn(T) -> T, x: T) -> T {
    return f(x)
}

fn inc(n: i32) -> i32 {
    return n + 1
}

fn main() -> i32 {
    var k = 10
    var add_k = fn (n: i32)|k| -> i32 { return n + k }
    var a: i32 = apply(inc, 1)
    var b: i32 = apply<i32>(add_k, 30)
    return a + b - 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: {{.*}}:18:12: error [R051E]: calling a value of type 'F' needs a bound that declares 'op ()'
// DIAG: {{.*}}:22:12: error [R051E]: calling a value of type 'F' needs a bound that declares 'op ()'
// DIAG: {{.*}}:26:12: error [R025E]: calling a value of type 'F' needs a bound that declares 'op ()'; none of the bounds of 'F' does
// DIAG: {{.*}}:30:12: error [SC116E]: calling a value of type 'F' through the 'op ()' of its bound is not yet supported
// DIAG-NOT: {{error|warning}}
