// A generic record whose field's type is a generic parameter, at an
// argument that is a record leaving a field unset, is built with that
// field unset too: `var b: Box<R>`, `Box<R>()`, braces that leave the field
// out, an instance nested in another, a record that keeps a field unset
// itself (Pair), a field of such an instance. So is a field a constructor
// sets only after a branch, and a generator's value. A field initializer
// folded to a constant (`done`) is a value of its own, not a part left
// unset. Each compiles and runs once every part is set before it is read.

struct R { var p: *i32  var ok: bool }
class <T> Box { pub var v: T  pub var n: i32 = 3 }
class <T> Pair { pub var v: T  pub var set: bool }
struct Holder { var b: Box<R>  var k: i32 = 1 }
struct Flagged { var done: bool = false  var n: i32 }

class Late {
    pub var r: R
    pub var n: i32

    fn Late(self, x: *i32, flip: bool) {
        self.n = 2
        if flip {
            self.n = 4
        }

        self.r = R { p: x, ok: flip }
    }
}

fn walk(x: *i32, n: i32) -> yield R {
    var r: R
    for var i = 0; i < n; ++i {
        r.p = x
        r.ok = i % 2 == 0
        yield r
    }
}

fn boxes(x: *i32, n: i32) -> yield Box<R> {
    for var i = 0; i < n; ++i {
        var b: Box<R>
        b.v.p = x
        b.v.ok = true
        b.n = i
        yield b
    }
}

fn main() -> i32 {
    var x = 10
    var b: Box<R>
    b.v.p = &x
    b.v.ok = true
    var c = Box<R>()
    c.v.p = &x
    c.v.ok = false
    var d = Box<R> { n: 5 }
    d.v.p = &x
    d.v.ok = true
    var bb: Box<Box<R>>
    bb.v.v.p = &x
    bb.v.v.ok = true
    var q: Pair<R>
    q.v.p = &x
    q.v.ok = true
    q.set = true
    var h: Holder
    h.b.v.p = &x
    h.b.v.ok = true
    var f: Flagged
    f.n = 1
    var l = Late(&x, true)
    if !b.v.ok || c.v.ok || !d.v.ok || !bb.v.v.ok || !q.set || !h.b.v.ok || f.done || !l.r.ok {
        return 1
    }

    var ws = 0
    for r in walk(&x, 3) {
        if r.ok {
            ws += *r.p
        }
    }

    var bs = 0
    for e in boxes(&x, 3) {
        bs += e.n + *e.v.p
    }

    // 10*5 + 3+3+5+3 + 1 + 1 + 4 + 20 + 33 - 117 = 6
    return (*b.v.p + *c.v.p + *d.v.p + *bb.v.v.p + *q.v.p + b.n + c.n + d.n + bb.n + h.k + f.n
            + l.n + ws + bs - 117)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 6
