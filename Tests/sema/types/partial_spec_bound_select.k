// A partial specialization selected by a conformance: a bound on one of
// its own type parameters (`<A, S impl Named> Pick<A, S>`) or the same
// conjunct in its `requires` clause (`Conf<*P> requires P impl Named`). It
// is chosen where its pattern matches and the argument conforms; an
// argument that does not conform takes the next candidate, here the
// primary. A more specialized pattern still wins over a bound, and of two
// bounded partials with one pattern the one whose bound holds is taken.
// Inside the partial its own Self is the partial, so a method reads the
// partial's fields. Each body has a field only it declares.
interface Named {
    fn name(const self) -> i32
}

interface Measured {
    fn size(const self) -> i32
}

class Seq {
    pub fn Seq(self) { }
    pub fn name(const self) -> i32 { return 3 }
}

struct <A, S> Pick {
    var prim: i32
}

struct <A, S impl Named> Pick<A, S> {
    var part: i32
}

struct <A, S> Pick<*A, S> {
    var ptr: i32
}

struct <T> Conf {
    var prim: i32
}

struct <P> Conf<*P> requires P impl Named {
    var part: i32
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

class <A, S> Holder {
    pub var prim: i32 = 1

    pub fn Holder(self) { }
    pub fn get(const self) -> i32 { return self.prim }
}

class <A, S impl Named> Holder<A, S> {
    pub var mine: i32 = 2

    pub fn Holder(self) { }
    pub fn get(const self) -> i32 { return self.mine }
}

fn main() -> i32 {
    var a = Pick<i32, Seq> { part: 1 }       // Seq conforms: the partial
    var b = Pick<i32, i64> { prim: 2 }       // i64 does not: the primary
    var c = Pick<*i32, Seq> { ptr: 3 }       // the pattern is more specialized
    var d = Conf<*Seq> { part: 4 }
    var e = Conf<*i64> { prim: 5 }
    var f = Conf<Seq> { prim: 6 }            // not a pointer: the pattern fails
    var g = Two<Seq> { named: 7 }            // only Named holds
    var h = Holder<i32, Seq>()
    var i = Holder<i32, i64>()
    return a.part + b.prim + c.ptr + d.part + e.prim + f.prim + g.named + h.get() + i.get() - 31
}

fn wrong() {
    var a = Pick<i32, i64> { part: 1 }
    var b = Pick<i32, Seq> { prim: 1 }
    var c = Conf<*i64> { part: 1 }
}

// An instance whose argument does not conform, named in a field's and a
// parameter's type: the primary, and nothing is reported where it is named.
struct Keeps {
    var p: Pick<i32, i64>
}

fn takes(p: Pick<i32, i64>) -> i32 {
    return p.prim
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: partial_spec_bound_select.k:83:{{[0-9]+}}: error [SC040E]: 'Pick' has no field named 'part'
// CHECK: partial_spec_bound_select.k:84:{{[0-9]+}}: error [SC040E]: 'Pick' has no field named 'prim'
// CHECK: partial_spec_bound_select.k:85:{{[0-9]+}}: error [SC040E]: 'Conf' has no field named 'part'
