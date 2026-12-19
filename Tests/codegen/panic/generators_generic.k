// A generator whose panic set names a generic parameter, run: a call reads
// the set at its arguments, and the handle is the one a concrete caller
// names for that set. Covered: a loop over a call caught, `next()` on a held
// handle, a set that is one element at the instance, a generic class's
// method read through the receiver, and a generic body that drives a call,
// and a handle it is given, passing the error on.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

fn <E> raising(n: i32, e: E) panic(E) -> yield i32 {
    for var i = 0; i < n; ++i { yield i }
    panic e
}

fn <E> with_e1(n: i32, e: E) panic(E, E1) -> yield i32 {
    if n < 0 { panic e }
    yield n
    panic E1 { code: 70 }
}

class <E> Src {
    var n: i32
    fn Src(self, n: i32) { self.n = n }
    fn items(self, e: E) panic(E) -> yield i32 {
        yield self.n
        panic e
    }
}

fn <E> forward(n: i32, e: E) panic(E) -> i32 {
    var s: i32 = 0
    for x in raising(n, e) { s += x }
    return s
}

fn <E> drive(g: PanicYield<i32, E>) panic(E) -> i32 {
    var s: i32 = 0
    for x in g { s += x }
    return s
}

fn main() -> i32 {
    // a loop over a call, the error caught
    var s: i32 = 0
    try { for x in raising(3, E1 { code: 40 }) { s += x } } catch e: E1 { s += e.code }
    if s != 0 + 1 + 2 + 40 { return 1 }

    // held, stepped to the error
    var g: PanicYield<i32, E2> = raising(1, E2 { why: 5 })
    var a: i32? = null
    try { a = g.next() } catch { return 2 }
    if a != 0 { return 3 }
    var w: i32 = 0
    try { var b = g.next() } catch e: E2 { w = e.why }
    if w != 5 { return 4 }

    // one element at E = E1
    var h: PanicYield<i32, E1> = with_e1(-1, E1 { code: 8 })
    var c: i32 = 0
    try { var v = h.next() } catch e: E1 { c = e.code }
    if c != 8 { return 5 }

    // two elements, each leaving at its step
    var k: i32 = 0
    try {
        var t = with_e1(4, E2 { why: 1 })
        k = unwrap!(t.next())
        var u = t.next()
    } catch e: E2 { k = -1 } catch e: E1 { k += e.code }
    if k != 74 { return 6 }

    // a generic class's method
    var src = Src<E2>(9)
    var m: i32 = 0
    try { for x in src.items(E2 { why: 3 }) { m += x } } catch e: E2 { m += e.why }
    if m != 12 { return 7 }

    // a generic body passes the error on
    var f = try forward(2, E1 { code: 20 }) catch e: E1 => e.code
    if f != 20 { return 8 }
    var d = try drive(raising(3, E2 { why: 30 })) catch e: E2 => e.why
    if d != 30 { return 9 }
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
