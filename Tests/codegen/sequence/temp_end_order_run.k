// A temporary lives to the end of the statement that makes it, however deep
// in the expression it stands, and the last one made is destroyed first:
// `read(D(1)) + read(D(2))` runs both reads before either destructor. In the
// header of an `if` or a `while` it ends before the body, and a `match` on a
// temporary keeps it to the end of the match. A parameter taken by value is
// the function's: it is destroyed when the call returns, after the locals,
// the last parameter first, before the caller goes on.
// `trace` records each read, body and destructor in the order they run.

import std::io::println

var trace: string = ""

fn say(const s: string) {
    trace.push_string(s)
}

class D {
    var n: i32
    fn D(self, n: i32) {
        self.n = n
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        other.n = -other.n
    }

    fn op finally(self) {
        say(f"~{self.n} ")
    }

    fn get(const self) -> i32 {
        say(f"get{self.n} ")
        return self.n
    }
}

fn mk(n: i32) -> D {
    return D(n)
}

fn g(const d: D) -> i32 {
    say(f"g{d.n} ")
    return d.n
}

fn h(x: i32) -> i32 {
    say(f"h{x} ")
    return x
}

fn add(a: i32, b: i32) -> i32 {
    say("add ")
    return a + b
}

fn run(a: D, b: D) {
    var local = D(9)
    say("run ")
}

fn ck(const want: string, code: i32) -> i32 {
    var got = trace.copy()
    trace.clear()
    if got != want {
        println(f"case {code}: got '{got}', want '{want}'")
        return 1
    }

    return 0
}

fn operators() -> i32 {
    var r = 0
    var a = g(D(1)) + g(D(2))
    r += ck("g1 g2 ~2 ~1 ", 1)
    var b = g(D(1)) < g(D(2))
    r += ck("g1 g2 ~2 ~1 ", 2)
    var c = g(D(1)) << g(D(2))
    r += ck("g1 g2 ~2 ~1 ", 3)
    var d = g(D(4)) / g(D(2))
    r += ck("g4 g2 ~2 ~4 ", 4)
    var e = g(D(4)) % g(D(3))
    r += ck("g4 g3 ~3 ~4 ", 5)
    var f = g(D(1)) & g(D(2))
    r += ck("g1 g2 ~2 ~1 ", 6)
    // three in a row
    var s = g(D(1)) + g(D(2)) + g(D(3))
    r += ck("g1 g2 g3 ~3 ~2 ~1 ", 7)
    return r + (if (a == 3 && b && c == 4 && d == 2 && e == 1 && f == 0 && s == 6) => 0 else => 1)
}

fn calls() -> i32 {
    var r = 0
    // Both are the caller's, borrowed by `g`: they outlive the outer call.
    var a = add(g(D(1)), g(D(2)))
    r += ck("g1 g2 add ~2 ~1 ", 20)
    // The operator is ordered in a block inside the argument.
    var b = h(g(D(1)) + g(D(2)))
    r += ck("g1 g2 h3 ~2 ~1 ", 21)
    var c = h(h(g(D(1)) + g(D(2))) + g(D(3)))
    r += ck("g1 g2 h3 g3 h6 ~3 ~2 ~1 ", 22)
    var d = mk(1).get() + mk(2).get()
    r += ck("get1 get2 ~2 ~1 ", 23)
    h(g(D(6)) / 2)
    r += ck("g6 h3 ~6 ", 24)
    return r + (if (a == 3 && b == 3 && c == 6 && d == 3) => 0 else => 1)
}

fn subscripts() -> i32 {
    var r  = 0
    var xs = [10, 20, 30]
    var a  = xs[g(D(1))] + xs[g(D(2))]
    r += ck("g1 g2 ~2 ~1 ", 30)
    xs[g(D(0))] = g(D(5))
    r += ck("g0 g5 ~5 ~0 ", 31)
    return r + (if (a == 50 && xs[0] == 5) => 0 else => 1)
}

fn holes() -> i32 {
    var s = f"{g(D(1))}{g(D(2))}"
    var r = ck("g1 g2 ~2 ~1 ", 40)
    return r + (if (s == "12") => 0 else => 1)
}

fn give() -> i32 {
    return g(D(1)) + g(D(2))
}

fn headers() -> i32 {
    var r = 0
    if g(D(1)) + g(D(2)) == 3 {
        say("body ")
    }

    r += ck("g1 g2 ~2 ~1 body ", 50)
    var i = 0
    while g(D(i)) + g(D(3)) < 4 {
        say("body ")
        i += 1
    }

    r += ck("g0 g3 ~3 ~0 body g1 g3 ~3 ~1 ", 51)
    match mk(7) {
        default { say("arm ") }
    }

    r += ck("arm ~7 ", 52)
    var x = give()
    r += ck("g1 g2 ~2 ~1 ", 53)
    return r + (if (x == 3) => 0 else => 1)
}

fn params() -> i32 {
    var r = 0
    var x = D(1)
    var y = D(2)
    run(x, y)
    r += ck("run ~9 ~2 ~1 ", 62)
    return r
}

fn main() -> i32 {
    return operators() + calls() + subscripts() + holes() + headers() + params()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
