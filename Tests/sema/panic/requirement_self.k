// A panicking interface requirement whose result names `Self`, in operator
// form (`a + a`) and method form (`a.add(a)`), is accepted: each conformer
// returns its own type and a call through a bound returns the bound's
// (Tests/codegen/panic/requirement_self_method.k runs them). A requirement
// whose result is a concrete type works too, operator form included
// (Tests/codegen/panic/operators.k, `Gauge`). A generic interface's stays
// SC116E (Tests/sema/panic/requirement_self_generic_gated.k).
struct E { var c: i32 }

interface Add {
    fn op + (const self, o: Self) panic(E) -> Self
}
interface Grow {
    fn add(const self, o: Self) panic(E) -> Self
}
interface Measure {
    fn op + (const self, o: i32) panic(E) -> i32
}

class N impl Add, Grow {
    var v: i32
    fn N(self, v: i32) { self.v = v }
    fn op + (const self, o: N) panic(E) -> N { return N(self.v + o.v) }
    fn add(const self, o: N) panic(E) -> N { return N(self.v + o.v) }
}

fn <T impl Add> twice(a: T) panic -> T { return a + a }
fn <T impl Grow> grow(a: T) panic -> T { return a.add(a) }
fn <T impl Measure> plus_one(a: T) panic -> i32 { return a + 1 }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-NOT: error [
