// A loop's body, a `catch` arm and a `finally` start from what any part of the
// code before them may have changed. A call typing makes of an operator, a
// conversion or a `for` counts there as a written one does, on a local whose
// type is inferred too.

class Box {
    pub var n: i32? = 41

    fn Box(self) { }

    fn op () (self, x: i32) -> i32 { self.n = null; return x }
    fn op in (self, x: i32) -> bool { self.n = null; return true }
    fn op in (self) -> yield i32 { self.n = null; yield 1 }
    fn op [] (self, i: i32) -> i32 { self.n = null; return i }
    fn op as (self) -> i32 { self.n = null; return 1 }
    fn op - (self) -> i32 { self.n = null; return 1 }
    fn clear(self) { self.n = null }
    fn look(const self) { }
}

class Outer {
    pub var b: Box = Box()

    fn Outer(self) { }
}

extend i32? {
    fn drop(self) { self = null }
}

struct Failed { pub var code: i32 }

fn reset(@inout n: i32?) { n = null }
fn may_fail() panic -> i32 { panic Failed { code: 1 } }

fn by_type() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            Box::clear(b)
        }
    }

    return r
}

fn call_operator() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            b(1)
        }
    }

    return r
}

fn containment() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            var k = 1 in b
        }
    }

    return r
}

fn iteration() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            for x in b { }
        }
    }

    return r
}

fn subscript() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            var k = b[1]
        }
    }

    return r
}

fn cast() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            var k = b as i32
        }
    }

    return r
}

fn negation() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            var k = -b
        }
    }

    return r
}

fn inout_field() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            reset(&b.n)
        }
    }

    return r
}

fn nullable_extension() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            b.n.drop()
        }
    }

    return r
}

fn nested_field() -> i32 {
    var o = Outer()
    var r = 0
    if o.b.n? {
        for var i = 0; i < 2; ++i {
            r += o.b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'o.b.n' may be null here
            o.b.clear()
        }
    }

    return r
}

fn only_read() -> i32 {
    var o = Outer()
    var r = 0
    if o.b.n? {
        for var i = 0; i < 2; ++i {
            r += o.b.n
            o.b.look()
        }
    }

    return r
}

fn in_catch() -> i32 {
    var b = Box()
    if b.n? {
        try {
            var k = b as i32
            may_fail()
        } catch {
            return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
        }
    }

    return 0
}

fn in_finally() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        finally { r = b.n + 1 }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
        var k = b as i32
    }

    return r
}

// A `for` inside a `try` or a `finally` of the body counts too.
fn walk_in_finally() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            finally { for x in b { r += x } }
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
        }
    }

    return r
}

fn walk_in_try() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            try {
                for x in b { r += x }
                may_fail()
                b.n = 3
            } catch { r += 10 }
        }
    }

    return r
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
    var r = 0
    if g.n? {
        for var i = 0; i < 2; ++i {
            r += g.n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'g.n' may be null here
            r += g[0].bump()
        }
    }

    return r
}

fn element_field() -> i32 {
    var g = Grid()
    var r = 0
    if g.n? {
        for var i = 0; i < 2; ++i {
            r += g.n
            // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'g.n' may be null here
            g[0].v = i
        }
    }

    return r
}

// DIAG-NOT: {{error|warning}}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
