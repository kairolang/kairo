// C++ needs a class defined before anything that builds or copies a type
// holding it, and the holder may name it only as a generic argument: `P?`, a
// tuple, a generic struct, an enum, an array in one, an imported optional. `P`
// is declared last and follows `string`, whose definition it needs itself.

ffi "c++" import "optional"

import std::io

struct <T> Box { var v: T }
struct <T> Opt { var v: cxx::std::optional<T> }
enum <T> May { Some { v: T }, None }

interface Maker {
    fn make(const self) -> P?
    fn both(const self) -> (P, i32)
}

struct Seed { var n: i32 }

extend Seed impl Maker {
    fn make(const self) -> P? {
        return P(self.n)
    }

    fn both(const self) -> (P, i32) {
        return (P(self.n), 2)
    }
}

extend Seed {
    fn op + (const self, const o: Seed) -> P? {
        return P(self.n + o.n)
    }

    fn op - (const self, const o: Seed) -> Box<P> {
        return Box<P> { v: P(self.n - o.n) }
    }

    fn op * (const self, const o: (P, i32)) -> i32 {
        return self.n * o.0.id() * o.1
    }
}

fn <T impl Copyable> dup(const x: T) -> T {
    return x.copy()
}

fn <M impl Maker> made(const m: M) -> i32 {
    var a? = m.make()
    var b  = m.both()
    return (a?.id() ?? 0) * 10 + b.0.id()
}

fn id_of(const p: P?) -> i32 {
    return p?.id() ?? 0
}

fn vectors() {
    var a: [P?]
    a.push(P(1))
    a.push(null)
    var b: [(P, i32)]
    b.push((P(2), 0))
    var c: [Box<P>]
    c.push(Box<P> { v: P(3) })
    var d: [(i32, P?)]
    d.push((0, P(4)))
    var e: [May<P>]
    e.push(May<P>::Some { v: P(5) })
    var f: [cxx::std::optional<P>]
    var g: [[P?]]
    var h: [[P; 2]?]
    g.push(a.copy())
    io::println(
        f"vectors {id_of(a[0])} {id_of(a[1])} {b[0].0.id()} {c[0].v.id()} {id_of(d[0].1)} {e.size()} {f.size()} {id_of(g[0][0])} {h.size()}",
    )
}

fn copies(const a: P?, const b: (P, i32), const c: Box<P>, const d: Opt<P>) {
    var w? = dup(a)
    var x  = dup(b)
    var y  = dup(c)
    var z  = dup(d)
    io::println(f"copies {id_of(w)} {x.0.id()} {y.v.id()} {z.v.has_value()}")
}

fn main() -> i32 {
    vectors()
    copies(
        P(6),
        (P(7), 0),
        Box<P> { v: P(8) },
        Opt<P> { v: cxx::std::optional<P>() },
    )

    io::println(f"witness {made(Seed { n: 3 })}")
    var s    = Seed { n: 5 }
    var t    = Seed { n: 2 }
    var sum? = s + t
    io::println(f"operators {id_of(sum)} {(s - t).v.id()} {s * (P(2), 3)}")
    return 0
}

class P {
    pub var name: string
    pub var n:    i32

    pub fn P(self, n: i32) {
        self.name = "p"
        self.n    = n
    }

    @copy pub fn P(self, const other: Self) {
        self.name = other.name.copy()
        self.n    = other.n
    }

    pub fn id(const self) -> i32 {
        return self.n
    }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      vectors 1 0 2 3 4 1 0 1 0
// CHECK-NEXT: copies 6 7 8 false
// CHECK-NEXT: witness 33
// CHECK-NEXT: operators 7 3 30
