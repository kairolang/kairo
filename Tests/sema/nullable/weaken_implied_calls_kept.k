// A call takes its operand `const self`, by value or `const`, or a check comes
// after it: what the check proved still holds, whichever way the call is
// written. weaken_implied_calls.k has the ones that end a check.

class Op {
    pub var n: i32? = 41

    fn Op(self) { }

    fn op () (const self, x: i32) -> i32 { return x }
    fn op in (const self, x: i32) -> bool { return true }
    fn op in (const self) -> yield i32 { yield 1 }
    fn op [] (const self, i: i32) -> i32 { return i }
    fn op as (const self) -> i32 { return 1 }
    pub fn op as (const self) -> string { return "s" }
    fn look(const self) { }
    fn clear(self) { self.n = null }
}

class Conv {
    pub var n: i32? = 41

    fn Conv(self) { }

    @implicit fn op as (const self) -> i32 { return 1 }
}

extend i32? {
    fn known(const self) -> bool { return self? }
}

fn two(a: i32, b: i32) -> i32 { return b }
fn value(n: i32?) { }
fn read_only(const n: i32?) { }

fn call_operator() -> i32 {
    var b = Op()
    if b.n? {
        b(1)
        return b.n + 1
    }

    return 0
}

fn containment() -> i32 {
    var b = Op()
    if b.n? {
        var k = 1 in b
        return b.n + 1
    }

    return 0
}

fn iteration() -> i32 {
    var b = Op()
    if b.n? {
        for x in b { }
        return b.n + 1
    }

    return 0
}

fn subscript() -> i32 {
    var b = Op()
    if b.n? {
        var k = b[1]
        return b.n + 1
    }

    return 0
}

// Both forms of the subscript: a use that only reads the element takes `op []`.
class Cell {
    pub var v: i32

    fn Cell(self) {
        self.v = 1
    }

    fn get(const self) -> i32 {
        return self.v
    }

    fn op () (const self, x: i32) -> i32 {
        return x
    }

    fn op in (const self) -> yield i32 {
        yield 1
    }
}

class Grid {
    pub var n:   i32?   = 41
    pub var raw: [Cell]

    fn Grid(self) {
        self.raw = [Cell()]
    }

    fn op [] (const self, i: usize) -> *const Cell {
        return const &self.raw[i]
    }

    fn op []= (self, i: usize) -> *Cell {
        self.n = null
        return &self.raw[i]
    }
}

fn an_element_read() -> i32 {
    var g = Grid()
    if g.n? {
        var r = g[0].get() + g[0].v + g[0](1)
        for x in g[0] {
            r += x
        }

        return g.n + r
    }

    return 0
}

fn an_element_read_in_loop() -> i32 {
    var g = Grid()
    var r = 0
    if g.n? {
        for var i = 0; i < 2; ++i {
            r += g.n + g[0].get() + g[0].v + g[0](1)
            for x in g[0] {
                r += x
            }
        }
    }

    return r
}

fn cast() -> i32 {
    var b = Op()
    if b.n? {
        var k = b as i32
        return b.n + 1
    }

    return 0
}

fn format() -> i32 {
    var b = Op()
    if b.n? {
        var s = f"{b}"
        return b.n + 1
    }

    return 0
}

fn by_type() -> i32 {
    var b = Op()
    if b.n? {
        Op::look(b)
        return b.n + 1
    }

    return 0
}

fn implicit_conversion() -> i32 {
    var b = Conv()
    if b.n? {
        var k: i32 = b
        return two(b, b.n + k)
    }

    return 0
}

fn nullable_itself(m: i32?) -> i32 {
    var n? = m
    if n? {
        value(n)
        read_only(n)
        n.known()
        return n + 1
    }

    return 0
}

fn checked_again() -> i32 {
    var b = Op()
    Op::clear(b)
    if b.n? {
        return b.n + 1
    }

    return 0
}

fn in_loop() -> i32 {
    var b = Op()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n + b[i] + (b as i32)
            for x in b { r += x }
        }
    }

    return r
}

// A place given to a parameter of its own type, or to a `*const` one, is used as
// it is: no conversion runs, in a loop either.
class Wide {
    pub var n: i32? = 41

    fn Wide(self) { }

    @implicit fn op as (self) -> i32 { self.n = null; return 1 }
    fn look(const self) { }
}

fn same_type(const w: Wide) { }
fn through_const(w: *const Wide) { }

fn as_it_is() -> i32 {
    var w = Wide()
    var r = 0
    if w.n? {
        for var i = 0; i < 2; ++i {
            r += w.n
            same_type(w)
            w.look()
            through_const(const &w)
        }
    }

    return r
}

fn <T impl Copyable> generic(t: T, m: i32?) -> i32 {
    var n? = m
    if n? {
        var c = t
        value(n)
        return n + 1
    }

    return 0
}

fn instance() -> i32 { return generic(1, 2) }


// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: %kairo %s --type-check-only
