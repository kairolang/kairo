// A generic bounded by an interface with an associated type takes a local, a
// field, an element and a loop variable, as it takes a temporary.

import std::io::println

interface Viewed {
    type Out

    fn twice(const self) -> i32
    fn raise(self)
}

interface Named derives Viewed {
    fn id(const self) -> i32
}

interface <K> Keyed {
    type Out

    fn at(const self, k: K) -> i32
}

struct Meters {
    var v: i32
}

extend Meters impl Named {
    type Out = i64

    fn twice(const self) -> i32 {
        return self.v * 2
    }

    fn raise(self) {
        self.v += 1
    }

    fn id(const self) -> i32 {
        return self.v + 100
    }
}

extend Meters impl Keyed<i32> {
    type Out = i64

    fn at(const self, k: i32) -> i32 {
        return self.v + k
    }
}

extend i32 impl Viewed {
    type Out = i32

    fn twice(const self) -> i32 {
        return self * 2
    }

    fn raise(self) {
        self += 1
    }
}

class Box {
    pub var m: Meters

    fn Box(self) {
        self.m = Meters { v: 30 }
    }
}

fn <T impl Viewed> twice_of(x: T) -> i32 {
    return x.twice()
}

fn <T impl Viewed> twice_of_const(const x: T) -> i32 {
    return x.twice()
}

fn <T impl Viewed> raised(@inout x: T) {
    x.raise()
}

fn <T impl Named> named(x: T) -> i32 {
    return x.id() + x.twice()
}

fn <T impl Keyed<i32>> keyed(x: T) -> i32 {
    return x.at(7)
}

fn <T impl Viewed> passed_on(x: T) -> i32 {
    var y = x
    return twice_of(y) + twice_of_const(y)
}

fn main() -> i32 {
    var m = Meters { v: 21 }
    const c = Meters { v: 4 }
    var b = Box()
    var xs = [Meters { v: 1 }, Meters { v: 2 }]
    var n = 5
    println(f"{twice_of(m)} {twice_of(c)} {twice_of(b.m)} {twice_of(xs[1])} {twice_of(n)}")
    println(f"{twice_of_const(m)} {twice_of(Meters { v: 8 })}")
    raised(&m)
    raised(&n)
    println(f"{m.v} {n}")
    println(f"{named(m)} {keyed(m)} {passed_on(m)}")

    var s = 0
    for x in xs {
        s += twice_of(x)
    }

    println(f"{s}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42 8 60 4 10
// CHECK-NEXT: 42 16
// CHECK-NEXT: 22 6
// CHECK-NEXT: 166 29 88
// CHECK-NEXT: 6
