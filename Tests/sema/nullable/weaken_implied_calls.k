// A call that typing makes of an operator, a cast, a conversion, a subscript, a
// `for` or a format takes its operand as a mutable `self` where the function it
// picks does, and ends the check on every field of it, as `b.clear()` does.
// weaken_implied_calls_kept.k has the uses that keep one.

class Op {
    pub var n: i32? = 41

    fn Op(self) { }

    fn op () (self, x: i32) -> i32 { self.n = null; return x }
    fn op in (self, x: i32) -> bool { self.n = null; return true }
    fn op in (self) -> yield i32 { self.n = null; yield 1 }
    fn op [] (self, i: i32) -> i32 { self.n = null; return i }
    fn op as (self) -> i32 { self.n = null; return 1 }
    fn op as (self) -> string { self.n = null; return "s" }
    fn clear(self) { self.n = null }
}

class Set {
    pub var n: i32? = 41

    fn Set(self) { }

    fn op []= (self, i: i32, v: i32) { self.n = null }
}

class Inner {
    fn Inner(self) { }
    fn look(const self) { }
    fn op + (const self, k: i32) -> i32 { return k }
}

class Conv {
    pub var n: i32? = 41

    fn Conv(self) { }

    @implicit fn op as (self) -> i32 { self.n = null; return 1 }
}

class Hop {
    pub var n: i32? = 41

    fn Hop(self) { }

    @implicit fn op as (self) -> Inner { self.n = null; return Inner() }
}

extend i32? {
    fn drop(self) { self = null }
}

fn take(k: i32) -> i32 { return k }
fn two(a: i32, b: i32) -> i32 { return b }

fn by_type() -> i32 {
    var b = Op()
    if b.n? {
        Op::clear(b)
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn call_operator() -> i32 {
    var b = Op()
    if b.n? {
        b(1)
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn containment() -> i32 {
    var b = Op()
    if b.n? {
        var k = 1 in b
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn iteration() -> i32 {
    var b = Op()
    if b.n? {
        for x in b { }
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn subscript() -> i32 {
    var b = Op()
    if b.n? {
        var k = b[1]
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn subscript_store() -> i32 {
    var b = Set()
    if b.n? {
        b[1] = 2
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn cast() -> i32 {
    var b = Op()
    if b.n? {
        var k = b as i32
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn format() -> i32 {
    var b = Op()
    if b.n? {
        var s = f"{b}"
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn implicit_init() -> i32 {
    var b = Conv()
    if b.n? {
        var k: i32 = b
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn implicit_argument() -> i32 {
    var b = Conv()
    if b.n? {
        take(b)
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn method_through_conversion() -> i32 {
    var b = Hop()
    if b.n? {
        b.look()
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn operator_through_conversion() -> i32 {
    var b = Hop()
    if b.n? {
        var k = b + 1
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
// DIAG-NEXT: note {{.*}}: this call takes what holds 'b.n' as a mutable 'self', so it may change 'b.n'
    }

    return 0
}

fn nullable_extension(m: i32?) -> i32 {
    var n? = m
    if n? {
        n.drop()
        return n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'n' may be null here
// DIAG-NEXT: note {{.*}}: this call may write what it is given here, so it may change 'n'
    }

    return 0
}

// The arguments convert in the order written, after each was typed.
fn read_after_conversion() -> i32 {
    var b = Conv()
    if b.n? {
        return two(b, b.n + 1)
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
    }

    return 0
}

fn read_before_conversion() -> i32 {
    var b = Conv()
    if b.n? {
        return two(b.n + 1, b)
    }

    return 0
}

// Both forms of the subscript: a use that writes the element takes `op []=`.
class Cell {
    pub var v: i32

    fn Cell(self) {
        self.v = 1
    }

    fn get(const self) -> i32 {
        return self.v
    }

    fn bump(self) -> i32 {
        self.v += 1
        return self.v
    }

    fn add(self, n: i32) -> i32 {
        self.v += n
        return self.v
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

fn element_method() -> i32 {
    var g = Grid()
    if g.n? {
        var k = g[0].bump()
        return g.n + k
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'g.n' may be null here
    }

    return 0
}

fn element_field() -> i32 {
    var g = Grid()
    if g.n? {
        g[0].v = 2
        return g.n + 1
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'g.n' may be null here
    }

    return 0
}

// The subscript runs before the argument.
fn element_argument() -> i32 {
    var g = Grid()
    if g.n? {
        return g[0].add(g.n + 1)
        // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'g.n' may be null here
    }

    return 0
}

// DIAG-NOT: {{error|warning}}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
