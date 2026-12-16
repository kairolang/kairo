// `unwrap!(x)` of a `T?` in a generic body takes the payload out of `x`, as a
// transfer of `x` does: at an instance whose T cannot be copied a later read
// of `x` is SC052E, with the instance named. An instance that copies T, and a
// body that takes the payload once, are fine at every instance. A const `x` is
// never moved from, so there such an instance is SC182E.

class Tracked {
    pub var id: i32
    pub fn Tracked(self, id: i32) {
        self.id = id
    }

    @move fn Tracked(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

class <T> Box {
    pub var v: T?

    pub fn Box(self, v: T) {
        self.v = v
    }

    pub fn twice(self) {
        var a = unwrap!(self.v)
        var b = unwrap!(self.v)
    }
}

fn <T> eat(v: T) { }

fn <T> twice(x: T?) {
    var a = unwrap!(x)
    var b = unwrap!(x)
}

fn <T> passed(x: T?) {
    eat(unwrap!(x))
    eat(unwrap!(x))
}

fn <T> tested(x: T?) -> bool {
    var a = unwrap!(x)
    return x == null
}

fn <T> field(b: Box<T>) {
    var a = unwrap!(b.v)
    var c = unwrap!(b.v)
}

fn <T> in_loop(x: T?) {
    for i in 0..2 {
        eat(unwrap!(x))
    }
}

fn <T> held(const x: T?) {
    var a = unwrap!(x)
}

fn <T> once(x: T?) -> T {
    var a = unwrap!(x)
    return a
}

fn <T> returned(x: T?) -> T {
    return unwrap!(x)
}

fn <T> either(x: T?, c: bool) {
    if c {
        eat(unwrap!(x))
        return
    }

    eat(unwrap!(x))
}

fn main() -> i32 {
    var n = Box<i32>(1)
    twice<i32>(1)
    passed<i32>(1)
    tested<i32>(1)
    field(n)
    n.twice()
    in_loop<i32>(1)
    held<i32>(1)
    once<Tracked>(Tracked(1))
    returned<Tracked>(Tracked(1))
    either<Tracked>(Tracked(1), true)
    twice<Tracked>(Tracked(1))
    passed<Tracked>(Tracked(1))
    tested<Tracked>(Tracked(1))
    var b = Box<Tracked>(Tracked(1))
    b.twice()
    field(b)
    in_loop<Tracked>(Tracked(1))
    held<Tracked>(Tracked(1))
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: unwrap_generic_moves_payload.k:94:5: error [SC052E]: 'unwrap!(x)' is used after being moved in 'twice<Tracked>': 'Tracked' cannot be copied, so the transfer moves it
// CHECK-DAG: unwrap_generic_moves_payload.k:95:5: error [SC052E]: 'unwrap!(x)' is used after being moved in 'passed<Tracked>': 'Tracked' cannot be copied, so the transfer moves it
// CHECK-DAG: unwrap_generic_moves_payload.k:96:5: error [SC052E]: 'unwrap!(x)' is used after being moved in 'tested<Tracked>': 'Tracked' cannot be copied, so the transfer moves it
// CHECK-DAG: unwrap_generic_moves_payload.k:97:13: error [SC052E]: 'unwrap!(self.v)' is used after being moved in 'Box<Tracked>': 'Tracked' cannot be copied, so the transfer moves it
// CHECK-DAG: unwrap_generic_moves_payload.k:99:5: error [SC052E]: 'unwrap!(b.v)' is used after being moved in 'field<Tracked>': 'Tracked' cannot be copied, so the transfer moves it
// CHECK-DAG: unwrap_generic_moves_payload.k:100:5: error [SC052E]: 'unwrap!(x)' is used after being moved in 'in_loop<Tracked>': 'Tracked' cannot be copied, so the transfer moves it
// CHECK-DAG: unwrap_generic_moves_payload.k:101:5: error [SC182E]: cannot copy a value of type 'Tracked' in 'held<Tracked>': 'unwrap!(x)' is const, so the transfer cannot move it
