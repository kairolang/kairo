// A generator that may panic: a panic set on a free generator (declared and
// inferred) and on a method (`op in`), a panicking call inside one, and the
// `for` loop that drives it. The error leaves the loop as a panic of the
// function the loop is in: a `try` around the loop catches it, a `panic`
// function passes it on. When it leaves, the generator's frame is destroyed:
// its locals' destructors and its `finally` run once, as they do when the
// loop ends or breaks.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

var drops: i32 = 0
var fins:  i32 = 0

class Guard {
    var id: i32
    fn Guard(self, id: i32) { self.id = id }
    @move fn Guard(self, other: Self) = default
    fn op finally(self) { drops += 1 }
}

fn may(n: i32) panic(E1) -> i32 {
    if n > 2 { panic E1 { code: n } }
    return n
}

fn gen(n: i32) panic(E1) -> yield i32 {
    var g = Guard(1)
    finally { fins += 1 }
    for var i: i32 = 0; i < n; ++i {
        yield may(i)
    }
}

fn inferred(n: i32) panic -> yield i32 {
    yield 10
    if n > 0 { panic E2 { why: n } }
    yield 20
}

class Reader {
    var fd: i32
    fn Reader(self, fd: i32) { self.fd = fd }
    fn op in (self) panic(E1) -> yield i32 {
        yield 1
        if self.fd < 0 { panic E1 { code: 9 } }
        yield 2
    }
}

fn sum(n: i32) panic(E1) -> i32 {
    var s: i32 = 0
    for x in gen(n) { s += x }
    return s
}

fn first_big(n: i32) panic(E1) -> i32 {
    for x in gen(n) { if x >= 1 { return x * 100 } }
    return -1
}

fn main() -> i32 {
    // caught by a typed arm: 0 + 1 + 2 arrive, then the error.
    var n: i32 = 0
    try {
        for e in gen(5) { n += e }
    } catch e: E1 {
        n = n * 10 + e.code
    }
    if n != 33 { return 1 }
    if drops != 1 || fins != 1 { return 2 }

    // no panic
    n = 0
    try { for e in gen(3) { n += e } } catch { n = -1 }
    if n != 3 { return 3 }
    if drops != 2 || fins != 2 { return 4 }

    // break, no panic
    try {
        for e in gen(9) { if e == 1 { break } }
    } catch { return 5 }
    if drops != 3 || fins != 3 { return 6 }

    // propagated through the caller's set
    var r: i32 = 0
    try { r = sum(2) } catch { r = -1 }
    if r != 1 { return 7 }
    try { r = sum(7) } catch e: E1 { r = -e.code }
    if r != -3 { return 8 }
    try { r = first_big(9) } catch { r = -1 }
    if r != 100 { return 9 }
    if drops != 6 || fins != 6 { return 10 }

    // inferred set, bare catch
    var t: i32 = 0
    try { for e in inferred(4) { t += e } } catch { t += 1 }
    if t != 11 { return 11 }
    t = 0
    try { for e in inferred(0) { t += e } } catch { t = -1 }
    if t != 30 { return 12 }

    // op in
    var rd = Reader(3)
    var q: i32 = 0
    try { for e in rd { q += e } } catch { q = -1 }
    if q != 3 { return 13 }
    var bad = Reader(-1)
    q = 0
    try { for e in bad { q += e } } catch e: E1 { q = q * 10 + e.code }
    if q != 19 { return 14 }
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
