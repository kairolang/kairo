// A comparison a type does not declare is derived from the operator a use
// of it is derived from, and the same holds for an interface requirement:
// `Eq`'s `op ==` is met by an `op <=>`, so a type with only `op <=>` is
// `Ord` (which derives `Eq`). The bound's `==` compares the `<=>` against
// Equal, as `a == b` on the type does. The `<=>` may be a member, an
// extension member, or a generic record's. A `!=` requirement is met by
// `op ==` and a `<` requirement by `op <=>` the same way.

import std::io

class Ver {
    pub var v: i32
    pub fn Ver(self, v: i32) {
        self.v = v
    }

    pub fn op <=> (const self, const o: Ver) -> Ordering {
        if self.v < o.v {
            return Ordering::Less
        }

        if self.v > o.v {
            return Ordering::Greater
        }

        return Ordering::Equal
    }
}

struct Tag {
    pub var t: i32
}

extend Tag {
    pub fn op <=> (const self, const o: Tag) -> Ordering {
        if self.t < o.t {
            return Ordering::Less
        }

        if self.t > o.t {
            return Ordering::Greater
        }

        return Ordering::Equal
    }
}

class <T impl Ord> Wrap impl Ord {
    pub var w: T
    pub fn Wrap(self, w: T) {
        self.w = w
    }

    pub fn op <=> (const self, const o: Wrap<T>) -> Ordering {
        return self.w <=> o.w
    }
}

class Id {
    pub var n: i32
    pub fn Id(self, n: i32) {
        self.n = n
    }

    pub fn op == (const self, const o: Id) -> bool = self.n == o.n
}

interface Differs {
    fn op != (const self, const o: Self) -> bool
}

interface Before {
    fn op < (const self, const o: Self) -> bool
}

fn <T impl Eq> same(a: T, b: T) -> bool {
    return a == b
}

fn <T impl Ord> smaller(a: T, b: T) -> T {
    if a < b || a == b {
        return a
    }

    return b
}

fn <T impl Differs> differs(a: T, b: T) -> bool {
    return a != b
}

fn <T impl Before> before(a: T, b: T) -> bool {
    return a < b
}

fn main() {
    io::println(
        f"ver {same(Ver(1), Ver(1))} {same(Ver(1), Ver(2))} {smaller(Ver(3), Ver(2)).v}",
    )

    var t4 = Tag { t: 4 }
    var t5 = Tag { t: 5 }
    var t9 = Tag { t: 9 }
    io::println(f"tag {same(t4, t4)} {smaller(t5, t9).t}")
    io::println(
        f"wrap {same(Wrap<i32>(7), Wrap<i32>(8))} {smaller(Wrap<i32>(7), Wrap<i32>(6)).w}",
    )

    io::println(f"ne {differs(Id(1), Id(1))} {differs(Id(1), Id(2))}")
    io::println(f"lt {before(Ver(1), Ver(2))} {before(Ver(2), Ver(1))}")
    var vs: [Ver] = [Ver(3), Ver(1), Ver(2)]
    vs.sort()
    io::println(f"sort {vs[0].v} {vs[1].v} {vs[2].v}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      ver true false 2
// CHECK-NEXT: tag true 5
// CHECK-NEXT: wrap false 6
// CHECK-NEXT: ne false true
// CHECK-NEXT: lt true false
// CHECK-NEXT: sort 1 2 3
