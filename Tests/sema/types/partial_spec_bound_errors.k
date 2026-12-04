// What a conformance in a partial specialization's clause cannot do yet,
// each one error at the partial, and none hiding what follows:
//   two bounded partials with one pattern whose bounds both hold are
//     ambiguous (SC157E): they are not ordered by their clauses;
//   a `derives` bound does not select (SC116E);
//   a conformance inside `!` does not select (SC116E).
interface Named {
    fn name(const self) -> i32
}

interface Measured {
    fn size(const self) -> i32
}

class Both {
    pub fn Both(self) { }
    pub fn name(const self) -> i32 { return 4 }
    pub fn size(const self) -> i32 { return 5 }
}

class Base {
    pub fn Base(self) { }
}

struct <T> Two {
    var prim: i32
}

struct <T impl Named> Two<T> {
    var named: i32
}

struct <T impl Measured> Two<T> {
    var sized: i32
}

struct <T> Der {
    var prim: i32
}

struct <P> Der<P> requires P derives Base {             // [gate]
    var part: i32                                       // [gate]
}                                                       // [gate]

struct <T> Not {
    var prim: i32
}

struct <P> Not<P> requires !(P impl Named) {            // [gate]
    var part: i32                                       // [gate]
}                                                       // [gate]

fn main() -> i32 {
    var later: Missing = 1                              // [gate]
    var t = Two<Both> { prim: 1 }
    return t.prim - 1
}

// --- lit wiring -----------------------------------------------------------
// The refusals are T's and stop Sema before the instance is checked, so the
// ambiguity is asked of a copy without them.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=GATE --implicit-check-not="error ["
// GATE: partial_spec_bound_errors.k:41:1: error [SC116E]: a partial specialization selected by a 'derives' bound is not yet supported
// GATE-NEXT: partial_spec_bound_errors.k:41:1: note [SC116N]: a 'requires' clause that selects a partial may hold `P impl I` on its own type parameters
// GATE: partial_spec_bound_errors.k:49:1: error [SC116E]: a partial specialization selected by a conformance other than 'P impl I' on one of its own type parameters is not yet supported
// GATE: partial_spec_bound_errors.k:54:16: error [R021E]: unknown type name 'Missing'
// RUN: sed 's|.*// \[gate\]$||' %s > %t.k
// RUN: { %kairo %t.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=AMB --implicit-check-not="error ["
// AMB: :55:13: error [SC157E]: ambiguous partial specializations of 'Two' for these arguments
// AMB-NEXT: :29:1: note [SC157N]: matches this partial specialization
// AMB-NEXT: :33:1: note [SC157N]: and this one, and neither is more specialized than the other
