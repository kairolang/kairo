// A source over the calling function's generic parameter whose ExactSize
// extension needs a bound the parameter does not have: the plain `collect`'s
// clause is not decided in the generic body, so the call stays ambiguous
// between the two declarations. So does one whose only ExactSize is an
// extension of one concrete instance.

import std::iter::*

interface Keyed {
    fn make(k: i64) -> Self
}

interface Marked {
    fn mark(const self) -> i32
}

class <E impl Keyed> Tagged {
    var lo: i64
}

extend <E impl Keyed> Tagged<E> impl Iterator {
    type Item = E
    fn next(self) -> E? = null
}

extend <E impl Keyed> Tagged<E> impl ExactSize requires E impl Marked {
    fn remaining(const self) -> usize = 0
}

fn <E impl Keyed> collect_tagged() -> [E] {
    return iter(Tagged<E> { lo: 0 }).collect<[E]>()
}


class Num impl Keyed {
    fn make(k: i64) -> Num = Num()
}

class <E impl Keyed> Pinned {
    var lo: i64
}

extend <E impl Keyed> Pinned<E> impl Iterator {
    type Item = E
    fn next(self) -> E? = null
}

extend Pinned<Num> impl ExactSize {
    fn remaining(const self) -> usize = 0
}

fn <E impl Keyed> collect_pinned() -> [E] {
    return iter(Pinned<E> { lo: 0 }).collect<[E]>()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: collect_in_generic_undecided.k:31:{{[0-9]+}}: error [SC064E]: call to 'collect' is ambiguous
// CHECK: collect_in_generic_undecided.k:53:{{[0-9]+}}: error [SC064E]: call to 'collect' is ambiguous
