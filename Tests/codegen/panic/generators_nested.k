// Generators that may panic, past the plain loop: move-only values and an
// error that owns one (nothing leaks and nothing is destroyed twice), a
// generator that drives another (the inner error leaves through the outer
// one), a generator that catches everything itself, a generic function, a
// generic record's and an extension's `op in`, nested loops with a `try`
// inside a body, labeled `break` / `continue`, and a method generator driven
// under a loop over a generator that does not panic.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

var live: i32 = 0

class Tok {
    var id: i32
    fn Tok(self, id: i32) { self.id = id  live += 1 }
    @move fn Tok(self, other: Self) { self.id = other.id  other.id = -1 }
    fn op finally(self) { if self.id >= 0 { live -= 1 } }
}

class Err {
    var t: Tok
    fn Err(self, id: i32) { self.t = Tok(id) }
    @move fn Err(self, other: Self) = default
}

fn may(n: i32) panic(E1) -> i32 {
    if n > 2 { panic E1 { code: n } }
    return n
}

// yields move-only values, panics with a payload that owns one
fn toks(n: i32) panic(Err) -> yield Tok {
    var keep = Tok(100)
    for var i: i32 = 0; i < n; ++i {
        if i == 3 { panic Err(i) }
        yield Tok(i)
    }
}

// a generator driving another one: the inner error leaves through this one
fn outer(n: i32) panic(E1, E2) -> yield i32 {
    for x in inner(n) { yield x + 1 }
    if n == 0 { panic E2 { why: 7 } }
}

fn inner(n: i32) panic(E1) -> yield i32 {
    for var i: i32 = 0; i < n; ++i { yield may(i) }
}

// no `panic`: everything is caught inside
fn quiet(n: i32) -> yield i32 {
    try {
        for x in inner(n) { yield x }
    } catch e: E1 {
        yield -e.code
    }
}

fn <T> rep(x: T, n: i32) panic(E1) -> yield T {
    for var i: i32 = 0; i < n; ++i {
        may(i)
        yield x
    }
}

class <T> Box {
    var v: T
    var n: i32
    fn Box(self, v: T, n: i32) { self.v = v  self.n = n }
    fn op in (const self) panic(E1) -> yield T {
        for var i: i32 = 0; i < self.n; ++i {
            if i == 2 { panic E1 { code: 22 } }
            yield self.v
        }
    }
}

struct P { var a: i32 }
extend P {
    fn op in (self) panic(E2) -> yield i32 {
        yield self.a
        panic E2 { why: self.a }
    }
}

fn nested(n: i32) panic(E1) -> i32 {
    var s: i32 = 0
    for a in inner(n) {
        for b in inner(a) { s += b }
        try {
            for c in inner(9) { s += c }
        } catch e: E1 { s += 100 }
    }
    return s
}

fn labeled() panic(E1) -> i32 {
    var s: i32 = 0
    outer_l: for a in inner(3) {
        for b in inner(3) {
            if b == 1 { continue outer_l }
            if a == 2 { break outer_l }
            s += 10
        }
    }
    return s
}

struct Bag { var n: i32 }
extend Bag {
    fn items(const self) panic(E1) -> yield i32 {
        for var i: i32 = 0; i < self.n; ++i { yield may(i) }
    }
}

fn plain(n: i32) -> yield i32 {
    for var i: i32 = 0; i < n; ++i { yield i }
}

// The error leaves a loop that is itself the body of a loop over a generator
// that does not panic: by a return here, by a jump to the arms in main.
fn under_plain(b: Bag) panic(E1) -> i32 {
    var s: i32 = 0
    for k in plain(2) {
        for x in b.items() { s += x + k }
    }
    return s
}

fn main() -> i32 {
    // move-only values and an owning payload: nothing leaks, nothing dies twice
    var got: i32 = 0
    try {
        for t in toks(9) { got += t.id }
    } catch e: Err {
        got = got * 10 + e.t.id
    }
    if got != 33 { return 1 }
    if live != 0 { return 2 }
    try { for t in toks(2) { got += t.id } } catch { return 3 }
    if got != 34 || live != 0 { return 4 }
    try { for t in toks(9) { if t.id == 1 { break } } } catch { return 5 }
    if live != 0 { return 6 }

    // through an outer generator
    var s: i32 = 0
    try { for x in outer(5) { s += x } } catch e: E1 { s = s * 10 + e.code } catch e: E2 { return 7 }
    if s != 63 { return 8 }
    s = 0
    try { for x in outer(0) { s += x } } catch e: E1 { return 9 } catch e: E2 { s = e.why }
    if s != 7 { return 10 }

    // caught inside a generator that does not panic
    s = 0
    for x in quiet(5) { s += x }
    if s != 0 { return 11 }

    // generic function, generic record, extension
    s = 0
    try { for x in rep<i32>(5, 9) { s += x } } catch e: E1 { s += e.code }
    if s != 18 { return 12 }
    var bx = Box<i32>(4, 5)
    s = 0
    try { for x in bx { s += x } } catch e: E1 { s += e.code }
    if s != 30 { return 13 }
    s = 0
    var pp = P { a: 6 }
    try { for x in pp { s += x } } catch e: E2 { s += e.why }
    if s != 12 { return 14 }

    // nested loops, a try inside a body, labels
    try { s = nested(3) } catch { return 15 }
    if s != 310 { return 16 }
    try { s = nested(4) } catch e: E1 { s = e.code }
    if s != 3 { return 17 }
    try { s = labeled() } catch { return 18 }
    if s != 20 { return 19 }

    // a method generator, under a loop over a generator that does not panic
    var bag = Bag { n: 4 }
    s = 0
    try {
        for k in plain(2) {
            for x in bag.items() { s += x + k }
        }
    } catch e: E1 { s += 1000 * e.code }
    if s != 3003 { return 20 }
    if (try under_plain(bag) catch e: E1 => -e.code) != -3 { return 21 }
    if (try under_plain(Bag { n: 2 }) catch e: E1 => -e.code) != 4 { return 22 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
