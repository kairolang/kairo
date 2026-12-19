// A generator that may panic, as a `fn` value: the value's type returns the
// handle that carries the set, and a call through it makes the handle. The
// error leaves at a step of that handle, a `for` loop or `next()`, caught or
// passed on like any other. A value whose type may panic holds the generator
// too: the call is wrapped, and it makes the handle as before.
struct E1 { var code: i32 }

fn count(n: i32) panic(E1) -> yield i32 {
    for var i = 0; i < n; ++i { yield i }
    panic E1 { code: 40 + n }
}

fn sum(f: fn(i32) -> PanicYield<i32, E1>, n: i32) panic(E1) -> i32 {
    var s: i32 = 0
    for x in f(n) { s += x }
    return s
}

fn main() -> i32 {
    // passed, driven by a loop
    var f: fn(i32) -> PanicYield<i32, E1> = count
    var t: i32 = 0
    try { t = sum(f, 3) } catch e: E1 { t = e.code }
    if t != 43 { return 1 }

    // held, stepped to the error
    var g = count
    var h = g(1)
    var a: i32? = null
    try { a = h.next() } catch { return 2 }
    if a != 0 { return 3 }
    var c: i32 = 0
    try { var b = h.next() } catch e: E1 { c = e.code }
    if c != 41 { return 4 }

    // widened to a type that may panic
    var w: fn(i32) panic(E1) -> PanicYield<i32, E1> = count
    var k: i32 = 0
    try {
        var hh = w(2)
        for x in hh { k += x + 1 }
    } catch e: E1 { k += e.code }
    if k != 1 + 2 + 42 { return 5 }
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
