// `x in c` with an enum that has payloads. `==` on one compares the variant
// and ignores the payloads (enums.mdx), so it is Eq and Hash by its variant:
// a vector, array, slice, set and map key, written and inferred, a generic
// instance in a vector and a set, a tuple holding one, a tuple of such tuples,
// a payload with no `==` of its own, and an enum laid out with no tag (one
// payload variant whose field has spare values) in a set.

struct NoEq {
    var a: i32 = 0
}

enum P {
    A { v: i32 },
    B,
    D { f: f64 },
}

enum Q {
    X { n: NoEq },
    Y,
}

enum Color {
    Red,
    Green,
}

enum Pick {
    Has { c: Color },
    Nothing,
}

enum <T> G {
    One { v: T },
    None,
}

fn in_slice(s: [P;]) -> bool {
    return P::B in s
}

fn main() -> i32 {
    var v: [P] = [P::A { v: 1 }, P::B]
    if !(P::A { v: 99 } in v) || !(P::B in v) || P::D { f: 1.0 } in v {
        return 10
    }

    var inferred = [P::D { f: 2.0 }, P::B]
    if !(P::D { f: 5.0 } in inferred) || P::A { v: 1 } in inferred {
        return 11
    }

    var a: [P; 2] = [P::A { v: 1 }, P::B]
    if !(P::B in a) || P::D { f: 0.0 } in a || !in_slice(a) {
        return 12
    }

    var s: {P} = {P::A { v: 1 }}
    if !(P::A { v: 7 } in s) || P::B in s {
        return 13
    }

    var m: {P: i32} = {P::D { f: 3.0 }: 1}
    if !(P::D { f: 9.0 } in m) || P::B in m {
        return 14
    }

    var q: [Q] = [Q::Y]
    if !(Q::Y in q) || Q::X { n: NoEq{} } in q {
        return 15
    }

    var g: [G<i32>] = [G<i32>::One { v: 1 }]
    if !(G<i32>::One { v: 2 } in g) || G<i32>::None in g {
        return 16
    }

    var t: [(P, i32)] = [(P::B, 1)]
    if !((P::B, 1) in t) || (P::B, 2) in t || (P::A { v: 1 }, 1) in t {
        return 17
    }

    var one = P::A { v: 1 }
    var two = P::A { v: 2 }
    if !(one == two) || P::B == one {
        return 18
    }

    var ps: {Pick} = {Pick::Has { c: Color::Red }}
    if !(Pick::Has { c: Color::Green } in ps) || Pick::Nothing in ps {
        return 19
    }

    var gs: {G<i32>} = {G<i32>::None}
    if !(G<i32>::None in gs) || G<i32>::One { v: 3 } in gs {
        return 20
    }

    var tt: [((P, i32), i32)] = [((P::B, 1), 2)]
    var ts: {((P, i32), i32)} = {((P::A { v: 1 }, 1), 2)}
    if !(((P::B, 1), 2) in tt) || ((P::B, 1), 3) in tt || ((P::A { v: 1 }, 1), 2) in tt {
        return 21
    }

    if !(((P::A { v: 9 }, 1), 2) in ts) || ((P::B, 1), 2) in ts {
        return 22
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
