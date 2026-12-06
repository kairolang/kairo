// A generator that may panic, held: stored in a variable or a field, passed
// to a function, returned from one, stepped with `next()` or driven by a
// `for` loop. The handle is a `PanicYield<T, E...>` that carries the set, so
// the error leaves at the step: `next()` and each turn of a loop are calls
// that may panic with it. A caught error ends the generator, and a handle
// dropped mid-way destroys the frame: locals' destructors and `finally` run
// once.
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

fn count(n: i32) panic(E1) -> yield i32 {
    var g = Guard(1)
    finally { fins += 1 }
    for var i = 0; i < n; ++i { yield i }
    panic E1 { code: 40 + n }
}

fn two(n: i32) panic(E2, E1) -> yield i32 {
    if n < 0 { panic E2 { why: n } }
    yield n
    panic E1 { code: 9 }
}

fn sum_loop(g: PanicYield<i32, E1>) panic(E1) -> i32 {
    var s: i32 = 0
    for x in g { s += x }
    return s
}

fn handed(n: i32) panic(E1) -> PanicYield<i32, E1> {
    return count(n)
}

class Holder {
    var g: PanicYield<i32, E1>
    fn Holder(self, g: PanicYield<i32, E1>) { self.g = move(g) }
    fn step(self) panic(E1) -> i32? { return self.g.next() }
}

fn first_two(n: i32) panic(E1) -> i32 {
    var g = count(n)
    var a = g.next()
    var b = g.next()
    return unwrap!(a) * 10 + unwrap!(b)
}

fn main() -> i32 {
    // stored, stepped to the error
    var g = count(2)
    var got: i32 = 0
    try {
        for var k = 0; k < 5; ++k {
            var v = g.next()
            if v == null { return 1 }
            got = got * 10 + unwrap!(v)
        }
    } catch e: E1 { got = got * 100 + e.code }
    if got != 1 * 100 + 42 { return 2 }
    if drops != 0 || fins != 0 { return 3 }

    // an error ends the generator: the next step is the end
    var after: i32? = 5
    try { after = g.next() } catch { return 4 }
    if after != null { return 4 }

    // dropped after the error: the frame is destroyed once
    drops = 0
    fins = 0
    {
        var h = count(3)
        try { for x in h { got += x } } catch { got = -1 }
    }
    if got != -1 || drops != 1 || fins != 1 { return 5 }

    // passed, driven by a loop
    var t: i32 = 0
    try { t = sum_loop(count(3)) } catch e: E1 { t = e.code }
    if t != 43 { return 6 }

    // returned, then stepped
    var r: i32 = 0
    try {
        var h = handed(1)
        r += unwrap!(h.next())
        r += unwrap!(h.next())
    } catch e: E1 { r += 1000 * e.code }
    if r != 41000 { return 7 }

    // in a field
    var hd = Holder(count(1))
    var s1: i32? = null
    var s2: i32 = -1
    s1 = try hd.step() catch => null
    try { var z = hd.step() } catch e: E1 { s2 = e.code }
    if s1 != 0 || s2 != 41 { return 8 }

    // propagates through the caller's set
    var p: i32 = 0
    try { p = first_two(1) } catch e: E1 { p = -e.code }
    if p != -41 { return 9 }
    try { p = first_two(4) } catch e: E1 { p = -e.code }
    if p != 1 { return 10 }

    // a set of two errors, each leaving at the step that raised it
    var w: i32 = 0
    try {
        var a = two(-3)
        var x = a.next()
    } catch e: E2 { w = e.why } catch e: E1 { w = 100 }
    if w != -3 { return 11 }
    try {
        var a = two(2)
        var x = a.next()
        var y = a.next()
    } catch e: E2 { w = 200 } catch e: E1 { w = e.code }
    if w != 9 { return 12 }

    // dropped mid-way, with no error taken: locals' destructors and `finally`
    // run once
    drops = 0
    fins = 0
    {
        var h = count(5)
        var x: i32? = null
        try { x = h.next() } catch { return 13 }
        if x == null { return 13 }
    }
    if drops != 1 || fins != 1 { return 14 }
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
