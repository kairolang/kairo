// A member reached through an operator in a generic body (`a == b`,
// `a + b`, `x in b`, `a < b`, `b[0]`, `b[0] = x`, `s as [E]`) is checked
// against the body's bounds where it is written, as a call of it is: the
// clause of the extension declaring it, or the member's own clause.
// R051E for an unbounded parameter (fix-it adding the bound), R025E for
// one bounded by something else. A bound, the caller's own clause or a
// concrete operand grants it.

interface Loud {
    fn shout(const self) -> i32
}

interface Quiet {
    fn hush(const self) -> i32
}

class <T> Box {
    pub var v: T
}

extend <T impl Eq> Box<T> {
    pub fn op == (const self, const o: Box<T>) -> bool {
        return self.v == o.v
    }

    pub fn op in (const self, const x: T) -> bool {
        return self.v == x
    }

    pub fn same(const self, const o: Box<T>) -> bool {
        return self.v == o.v
    }
}

extend <T impl Loud> Box<T> {
    pub fn op + (const self, const o: Box<T>) -> i32 {
        return self.v.shout() + o.v.shout()
    }
}

class <T> Cell {
    pub var v: T
    pub fn op < (const self, const o: Cell<T>) -> bool requires T impl Loud {
        return self.v.shout() < o.v.shout()
    }

    pub fn op [] (const self, i: usize) -> i32 requires T impl Loud {
        return self.v.shout()
    }

    pub fn op []= (self, i: usize, x: T) requires T impl Loud {
        self.v = x
    }
}

fn <E> eq(const a: Box<E>, const b: Box<E>) -> bool {
    return a == b
}

fn <E> ne(const a: Box<E>, const b: Box<E>) -> bool {
    return a != b
}

fn <E> has(const b: Box<E>, const x: E) -> bool {
    return x in b
}

fn <E> method(const a: Box<E>, const b: Box<E>) -> bool {
    return a.same(b)
}

fn <E> add(const a: Box<E>, const b: Box<E>) -> i32 {
    return a + b
}

fn <E impl Quiet> add_other(const a: Box<E>, const b: Box<E>) -> i32 {
    return a + b
}

fn <E> less(const a: Cell<E>, const b: Cell<E>) -> bool {
    return a < b
}

fn <E impl Quiet> less_other(const a: Cell<E>, const b: Cell<E>) -> bool {
    return a < b
}

fn <E> read(const c: Cell<E>) -> i32 {
    return c[0]
}

fn <E> write(c: Cell<E>, x: E) {
    c[0] = x
}

fn <E> to_vector(s: [E;]) -> [E] {
    return s as [E]
}

fn <E impl Eq> eq_ok(const a: Box<E>, const b: Box<E>) -> bool {
    return a == b && a.same(b) && !(a != b) && a.v in b
}

fn <E> eq_clause(const a: Box<E>, const b: Box<E>) -> bool requires E impl Eq {
    return a == b
}

fn <E impl Loud> loud_ok(c: Cell<E>, const a: Box<E>, x: E) -> i32 {
    c[0] = x
    if c < c {
        return 0
    }

    return c[0] + (a + a)
}

fn <E impl Copyable> to_vector_ok(s: [E;]) -> [E] {
    return s as [E]
}

fn concrete(const a: Box<i32>, const b: Box<i32>) -> bool {
    return a == b && 1 in a && a.same(b)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: operator_requires_generic_caller.k:57:12: error [R051E]: 'op ==' needs 'E' to implement 'Eq'
// CHECK-DAG: fix-it:{{.*}}{56:6-56:6}:" impl Eq"
// CHECK-DAG: operator_requires_generic_caller.k:61:12: error [R051E]: 'op ==' needs 'E' to implement 'Eq'
// CHECK-DAG: fix-it:{{.*}}{60:6-60:6}:" impl Eq"
// CHECK-DAG: operator_requires_generic_caller.k:65:12: error [R051E]: 'op in' needs 'E' to implement 'Eq'
// CHECK-DAG: fix-it:{{.*}}{64:6-64:6}:" impl Eq"
// CHECK-DAG: operator_requires_generic_caller.k:69:12: error [R051E]: 'same' needs 'E' to implement 'Eq'
// CHECK-DAG: fix-it:{{.*}}{68:6-68:6}:" impl Eq"
// CHECK-DAG: operator_requires_generic_caller.k:73:12: error [R051E]: 'op +' needs 'E' to implement 'Loud'
// CHECK-DAG: fix-it:{{.*}}{72:6-72:6}:" impl Loud"
// CHECK-DAG: operator_requires_generic_caller.k:77:12: error [R025E]: 'op +' needs 'E' to implement 'Loud'; none of the bounds of 'E' does
// CHECK-DAG: operator_requires_generic_caller.k:81:12: error [R051E]: 'op <' needs 'E' to implement 'Loud'
// CHECK-DAG: fix-it:{{.*}}{80:6-80:6}:" impl Loud"
// CHECK-DAG: operator_requires_generic_caller.k:85:12: error [R025E]: 'op <' needs 'E' to implement 'Loud'; none of the bounds of 'E' does
// CHECK-DAG: operator_requires_generic_caller.k:89:12: error [R051E]: 'op []' needs 'E' to implement 'Loud'
// CHECK-DAG: fix-it:{{.*}}{88:6-88:6}:" impl Loud"
// CHECK-DAG: operator_requires_generic_caller.k:93:5: error [R051E]: 'op []=' needs 'E' to implement 'Loud'
// CHECK-DAG: fix-it:{{.*}}{92:6-92:6}:" impl Loud"
// CHECK-DAG: operator_requires_generic_caller.k:97:12: error [R051E]: 'op as' needs 'E' to implement 'Copyable'
// CHECK-DAG: fix-it:{{.*}}{96:6-96:6}:" impl Copyable"
