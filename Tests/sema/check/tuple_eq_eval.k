// In an eval context a tuple's == is eval where every element compares by
// its builtin ==; an element that compares through its own op == is not.

struct P {
    var a: i32 = 0

    eval fn op == (const self, const o: P) -> bool = self.a == o.a
}

fn main() -> i32 {
    eval OK = (1, (2u8, 'c')) == (1, (2u8, 'c'))
    eval NO = (P{a: 1}, 2) == (P{a: 1}, 2)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: tuple_eq_eval.k:12:15: error [SC189E]: an eval context can use only 'eval' operators; this one is not 'eval'
