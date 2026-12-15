// An eval fn's comparison through a bound is the type argument's own operator,
// so an argument whose operator is not eval is an error where the instance is
// used, with the chain that reached it. Where no instance can answer (a member
// of a generic record, an operator that is no comparison) it is an error in
// the body.

eval fn <T impl Eq> same(const a: T, const b: T) -> bool {
    return a == b
}

eval fn <T impl Eq> twice(const a: T, const b: T) -> bool {
    return same(a, b)
}

struct Slow {
    var x: i32 = 0

    fn op == (const self, const o: Slow) -> bool {
        return self.x == o.x
    }
}

struct Fast {
    var x: i32 = 0

    eval fn op == (const self, const o: Fast) -> bool = self.x == o.x
}

struct <T> Wrap {
    var x: T
}

extend <T impl Eq> Wrap<T> impl Eq {
    pub eval fn op == (const self, const o: Wrap<T>) -> bool {
        return self.x == o.x
    }
}

eval GOOD = twice(Fast { x: 1 }, Fast { x: 1 }) && twice(1, 1)
eval BAD  = twice(Slow { x: 1 }, Slow { x: 1 })
eval DEEP = same(
    Wrap<Slow> { x: Slow { x: 1 } },
    Wrap<Slow> { x: Slow { x: 1 } },
)

struct <T impl Eq> Cell {
    var v: T

    eval fn op == (const self, const o: Cell<T>) -> bool {
        return self.v == o.v
    }
}

interface Add {
    fn op + (const self, const o: Self) -> Self
}

eval fn <T impl Add> sum(const a: T, const b: T) -> T {
    return a + b
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: bound_compare_reject.k:40:13: error [SC189E]: an eval context can use only 'eval' operators; this one is not 'eval'
// CHECK-DAG: bound_compare_reject.k:8:12: note [I900N]: 'same<Slow>' uses the operator here
// CHECK-DAG: bound_compare_reject.k:18:5: note [SC189N]: the operator is declared here
// CHECK-DAG: bound_compare_reject.k:12:12: note [I900N]: in instantiation of 'same<Slow>' required here
// CHECK-DAG: bound_compare_reject.k:41:13: error [SC189E]: an eval context can use only 'eval' operators; this one is not 'eval'
// CHECK-DAG: bound_compare_reject.k:35:16: note [I900N]: 'same<Wrap<Slow>>' uses the operator here
// CHECK-DAG: bound_compare_reject.k:50:16: error [SC189E]: an eval context can use only 'eval' operators; this one is not 'eval'
// CHECK-DAG: bound_compare_reject.k:59:12: error [SC189E]: an eval context can use only 'eval' operators; this one is not 'eval'
