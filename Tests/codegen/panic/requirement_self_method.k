// A panicking method requirement whose result names `Self`
// (`fn add(const self, o: Self) panic(E) -> Self`): each conformer returns
// its own type (a class's member, an extension's), and a call through a
// bound returns the bound's type in method form (`a.add(b)`, `p->add(b)`),
// operator form (`a + b`) and the `s = s + a` that `s += a` makes of
// `op +`. A result `Self?` reads the same way. A requirement inherited
// through a composed interface, static or not, reads `Self` as the
// conformer too.

import std::io::println

struct Over {
    var at: i32
}

interface Add {
    fn op + (const self, o: Self) panic(Over) -> Self
}

interface Grow {
    fn add(const self, o: Self) panic(Over) -> Self
    fn half(const self) panic(Over) -> Self?
}

class N impl Add, Grow {
    pub var v: i32
    fn N(self, v: i32) { self.v = v }

    fn op + (const self, o: N) panic(Over) -> N {
        if self.v + o.v > 100 {
            panic Over { at: self.v + o.v }
        }

        return N(self.v + o.v)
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
}

// Met by an extension's members, which the witness forwards to.
struct M {
    var v: i32
}

extend M impl Grow {
    fn add(const self, o: M) panic(Over) -> M {
        if self.v + o.v > 100 {
            panic Over { at: 0 - (self.v + o.v) }
        }

        return M { v: self.v + o.v }
    }

    // A conformer may raise less than its requirement.
    fn half(const self) -> M? {
        return M { v: self.v / 2 }
    }
}

// Composed: the requirements of Make and Grow are read with `Self` as the
// conformer of Built and Summed.
interface Make {
    static fn make(v: i32) panic(Over) -> Self
}

interface Built derives Make {
    fn get(const self) -> i32
}

interface Summed derives Grow {
    fn get(const self) -> i32
}

class P impl Built, Summed {
    pub var v: i32
    fn P(self, v: i32) { self.v = v }

    fn get(const self) -> i32 {
        return self.v
    }

    static fn make(v: i32) panic(Over) -> P {
        if v < 0 {
            panic Over { at: v }
        }

        return P(v)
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

fn <T impl Add> twice(a: T) panic(Over) -> T {
    return a + a
}

fn <T impl Add> thrice(a: T) panic(Over) -> T {
    var s = a + a
    s += a
    return s
}

fn <T impl Grow> grow(a: T, b: T) panic(Over) -> T {
    return a.add(b)
}

fn <T impl Grow> grow_at(p: *T, b: T) panic(Over) -> T {
    return p->add(b)
}

fn <T impl Grow> halve(a: T) panic(Over) -> T? {
    return a.half()
}

// Caught where the call is made, and bound to a local before it is returned.
fn <T impl Grow> or_else(a: T, fallback: T) -> T {
    return try a.add(a) catch e: Over => fallback
}

fn <T impl Grow> held(a: T) panic(Over) -> T {
    var x = a.add(a)
    return x
}

fn <T impl Built> build(v: i32) panic(Over) -> T {
    return T::make(v)
}

fn <T impl Summed> doubled(a: T) panic(Over) -> i32 {
    var s = a.add(a)
    return s.get()
}

fn main() -> i32 {
    var bad = 0
    var a1 = try twice(N(20)) catch e: Over => N(-1)
    if a1.v != 40 { bad += 1 }
    var a2 = try twice(N(60)) catch e: Over => N(0 - e.at)
    if a2.v != -120 { bad += 2 }
    var a3 = try thrice(N(10)) catch e: Over => N(-1)
    if a3.v != 30 { bad += 4 }
    var a4 = try thrice(N(40)) catch e: Over => N(0 - e.at)
    if a4.v != -120 { bad += 8 }
    var g1 = try grow(N(3), N(4)) catch e: Over => N(-1)
    if g1.v != 7 { bad += 16 }
    var g2 = try grow(M { v: 70 }, M { v: 50 }) catch e: Over => M { v: e.at }
    if g2.v != -120 { bad += 32 }
    var at = N(5)
    var g3 = try grow_at(&at, N(6)) catch e: Over => N(-1)
    if g3.v != 11 { bad += 64 }
    var h1: N? = try halve(N(8)) catch e: Over => N(-1)
    if !h1? || h1.v != 4 { bad += 128 }
    var h2: N? = try halve(N(7)) catch e: Over => N(-1)
    if h2? { bad += 256 }
    var h3: N? = try halve(N(-3)) catch e: Over => N(e.at)
    if !h3? || h3.v != -3 { bad += 512 }
    var h4: M? = try halve(M { v: 9 }) catch e: Over => M { v: -1 }
    if !h4? || h4.v != 4 { bad += 1024 }
    var o1 = or_else(N(80), N(9))
    if o1.v != 9 { bad += 2048 }
    var o2 = or_else(N(8), N(9))
    if o2.v != 16 { bad += 4096 }
    var k1 = try held(N(2)) catch e: Over => N(-1)
    if k1.v != 4 { bad += 8192 }

    // The conformer's own members, called without a bound.
    var d1 = try (N(1) + N(2)).v catch e: Over => -1
    if d1 != 3 { bad += 16384 }
    var d2 = try N(1).add(N(100)).v catch e: Over => 0 - e.at
    if d2 != -101 { bad += 32768 }

    var p1 = try build<P>(7) catch e: Over => P(-1)
    if p1.get() != 7 { bad += 65536 }
    var p2 = try build<P>(-5) catch e: Over => P(e.at)
    if p2.get() != -5 { bad += 131072 }
    var s1 = try doubled(P(30)) catch e: Over => -1
    if s1 != 60 { bad += 262144 }
    var s2 = try doubled(P(70)) catch e: Over => 0 - e.at
    if s2 != -140 { bad += 524288 }
    println(f"bad={bad}")

    return bad
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}} [
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: bad=0
