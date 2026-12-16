// A panicking requirement of a generic interface whose result names `Self`
// (`interface <E> Grow { fn add(const self, o: Self) panic(E) -> Self }`):
// each conformer returns its own type with the interface's arguments read
// in the set and the result, and a call through a bound returns the
// bound's type, in method form and operator form, caught or passed on,
// with the interface's argument concrete or the caller's parameter.

import std::io::println

struct Over {
    var at: i32
}

struct Odd {
    var v: i32
}

interface <E> Grow {
    fn add(const self, o: Self) panic(E) -> Self
    fn half(const self) panic(E) -> Self?
}

interface <E> Plus {
    fn op + (const self, o: Self) panic(E) -> Self
}

interface <X, E> Split {
    fn split(const self, by: X) panic(E) -> (Self, X)
}

class N impl Grow<Over>, Plus<Over>, Split<i64, Odd> {
    pub var v: i32
    fn N(self, v: i32) {
        self.v = v
    }

    fn add(const self, o: N) panic(Over) -> N {
        if self.v + o.v > 100 {
            panic Over { at: self.v + o.v }
        }

        return N(self.v + o.v)
    }

    fn half(const self) panic(Over) -> N? {
        if self.v < 0 {
            panic Over { at: self.v }
        }

        if self.v % 2 != 0 {
            return null
        }

        return N(self.v / 2)
    }

    fn op + (const self, o: N) panic(Over) -> N {
        if self.v + o.v > 100 {
            panic Over { at: 0 - (self.v + o.v) }
        }

        return N(self.v + o.v)
    }

    fn split(const self, by: i64) panic(Odd) -> (N, i64) {
        if self.v % 2 != 0 {
            panic Odd { v: self.v }
        }

        return (N(self.v / 2), by)
    }
}

// Another instance of the interface, met by an extension's members.
struct M {
    var v: i32
}

extend M impl Grow<Odd> {
    fn add(const self, o: M) panic(Odd) -> M {
        if o.v % 2 != 0 {
            panic Odd { v: o.v }
        }

        return M { v: self.v + o.v }
    }

    // A conformer may raise less than its requirement.
    fn half(const self) -> M? {
        return M { v: self.v / 2 }
    }
}

// A generic conformer: its own parameter stays in the result.
class <T impl Copyable> Box impl Grow<Over> {
    pub var v: T
    pub var n: i32
    fn Box(self, v: T, n: i32) {
        self.v = v
        self.n = n
    }

    fn add(const self, o: Box<T>) panic(Over) -> Box<T> {
        if self.n + o.n > 100 {
            panic Over { at: self.n + o.n }
        }

        return Box<T>(o.v, self.n + o.n)
    }

    fn half(const self) panic(Over) -> Box<T>? {
        return Box<T>(self.v, self.n / 2)
    }
}

// Inherited through a composed interface with a parameter of its own name.
interface <X> Deep derives Grow<X> {
    fn get(const self) -> i32
}

class P impl Deep<Over> {
    pub var v: i32
    fn P(self, v: i32) {
        self.v = v
    }

    fn get(const self) -> i32 {
        return self.v
    }

    fn add(const self, o: P) panic(Over) -> P {
        if self.v + o.v > 100 {
            panic Over { at: self.v + o.v }
        }

        return P(self.v + o.v)
    }

    fn half(const self) panic(Over) -> P? {
        return P(self.v / 2)
    }
}

fn <T impl Grow<Over>> grow(a: T, b: T) panic(Over) -> T {
    return a.add(b)
}

fn <T impl Grow<Over>> grow_at(p: *T, b: T) panic(Over) -> T {
    return p->add(b)
}

// The set is the caller's parameter.
fn <E, T impl Grow<E>> grow_any(a: T, b: T) panic(E) -> T {
    var x = a.add(b)
    return x
}

fn <T impl Grow<Over>> halve(a: T) panic(Over) -> T? {
    return a.half()
}

fn <T impl Plus<Over>> thrice(a: T) panic(Over) -> T {
    var s = a + a
    s += a
    return s
}

fn <T impl Split<i64, Odd>> split_of(a: T) panic(Odd) -> (T, i64) {
    return a.split(7)
}

fn <T impl Deep<Over>> doubled(a: T) panic(Over) -> i32 {
    var s = a.add(a)
    return s.get()
}

// Caught inside the generic body, method form and operator form.
fn <T impl Grow<Over>> add_or(a: T, fallback: T) -> T {
    return try a.add(a) catch e: Over => fallback
}

fn <T impl Plus<Over>> plus_or(a: T, fallback: T) -> T {
    return try a + a catch e: Over => fallback
}

fn shown(h: N?) -> i32 {
    if h? {
        return h.v
    }

    return 1000
}

fn main() -> i32 {
    var a1 = try grow(N(3), N(4)) catch e: Over => N(-1)
    var a2 = try grow(N(60), N(70)) catch e: Over => N(0 - e.at)
    var at = N(5)
    var a3 = try grow_at(&at, N(6)) catch e: Over => N(-1)
    println(f"grow {a1.v} {a2.v} {a3.v}")

    var b1 = try grow_any<Over>(N(1), N(2)) catch e: Over => N(-1)
    var b2 = try grow_any<Odd>(M { v: 1 }, M { v: 4 }) catch e: Odd => M { v: -1 }
    var b3 = try grow_any<Odd>(M { v: 1 }, M { v: 3 }) catch e: Odd => M { v: 0 - e.v }
    println(f"any {b1.v} {b2.v} {b3.v}")

    var h1: N? = try halve(N(8)) catch e: Over => N(-1)
    var h2: N? = try halve(N(7)) catch e: Over => N(-1)
    var h3: N? = try halve(N(-3)) catch e: Over => N(e.at)
    println(f"half {shown(h1)} {shown(h2)} {shown(h3)}")

    var t1 = try thrice(N(10)) catch e: Over => N(-1)
    var t2 = try thrice(N(40)) catch e: Over => N(e.at)
    // A builtin meets it with its own operator.
    var t3 = try thrice(5) catch e: Over => e.at
    println(f"plus {t1.v} {t2.v} {t3}")

    var s1 = try split_of(N(12)) catch e: Odd => (N(-1), 0)
    var s2 = try split_of(N(13)) catch e: Odd => (N(0 - e.v), 0)
    println(f"split {s1.0.v} {s1.1} {s2.0.v} {s2.1}")

    var x1 = try grow(Box<i64>(1, 20), Box<i64>(2, 30)) catch e: Over => Box<i64>(0, -1)
    var x2 = try grow(Box<i64>(1, 80), Box<i64>(2, 30)) catch e: Over => Box<i64>(0, 0 - e.at)
    println(f"box {x1.v} {x1.n} {x2.v} {x2.n}")

    var d1 = try doubled(P(30)) catch e: Over => -1
    var d2 = try doubled(P(70)) catch e: Over => 0 - e.at
    println(f"deep {d1} {d2}")

    println(
        f"or {add_or(N(8), N(9)).v} {add_or(N(80), N(9)).v} {plus_or(N(8), N(9)).v} {plus_or(N(80), N(9)).v}",
    )

    // The conformer's own member, called without a bound.
    var o1 = try N(1).add(N(100)).v catch e: Over => 0 - e.at
    var o2 = try (N(1) + N(2)).v catch e: Over => -1
    println(f"own {o1} {o2}")
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}} [
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: grow 7 -130 11
// CHECK-NEXT: any 3 5 -3
// CHECK-NEXT: half 4 1000 -3
// CHECK-NEXT: plus 30 -120 15
// CHECK-NEXT: split 6 7 -13 0
// CHECK-NEXT: box 2 50 0 -110
// CHECK-NEXT: deep 60 -140
// CHECK-NEXT: or 16 9 16 9
// CHECK-NEXT: own -101 3
