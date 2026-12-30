// Only a temporary that was made is destroyed. An operand of `&&`, `||` or
// `??`, or an arm of an `if` expression, that did not run leaves nothing to
// destroy; one that ran keeps its temporary to the end of the statement. A
// panic, a `return`, a `break` or a `continue` taken in the middle of an
// expression destroys what was made before it, the last first.
// `trace` records each read, body and destructor in the order they run.

import std::io::println

var trace: string = ""

fn say(const s: string) {
    trace.push_string(s)
}

struct Bad { var n: i32 }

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
}

fn g(const d: D) -> i32 {
    say(f"g{d.n} ")
    return d.n
}

fn pg(const d: D) panic(Bad) -> i32 {
    say(f"pg{d.n} ")
    if d.n > 5 {
        panic Bad { n: d.n }
    }

    return d.n
}

fn h(x: i32) -> i32 {
    say(f"h{x} ")
    return x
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

fn arms(t: bool, f: bool) -> i32 {
    var r = 0
    var a = (g(D(1)) == 1 && g(D(2)) == 2) == (g(D(3)) == 3)
    r += ck("g1 g2 g3 ~3 ~2 ~1 ", 1)
    var b = (g(D(1)) == 0 && g(D(2)) == 2) == (g(D(3)) == 3)
    r += ck("g1 g3 ~3 ~1 ", 2)
    var c = (g(D(1)) == 1 || g(D(2)) == 2) == (g(D(3)) == 3)
    r += ck("g1 g3 ~3 ~1 ", 3)
    var d = (g(D(1)) == 0 || g(D(2)) == 2) == (g(D(3)) == 3)
    r += ck("g1 g2 g3 ~3 ~2 ~1 ", 4)

    var none: i32? = null
    var some: i32? = 4
    var e          = (none ?? g(D(1))) + g(D(2))
    r += ck("g1 g2 ~2 ~1 ", 5)
    var i = (some ?? g(D(1))) + g(D(2))
    r += ck("g2 ~2 ", 6)

    var j = (if (t) => g(D(1)) else => g(D(2))) + g(D(3))
    r += ck("g1 g3 ~3 ~1 ", 7)
    var k = (if (f) => g(D(1)) else => g(D(2))) + g(D(3))
    r += ck("g2 g3 ~3 ~2 ", 8)
    return r + (if (a && !b && c && d && e == 3 && i == 6 && j == 4 && k == 5) => 0 else => 1)
}

fn sum(a: i32, b: i32) panic(Bad) -> i32 {
    return pg(D(a)) + pg(D(b))
}

fn nested(a: i32, b: i32) panic(Bad) -> i32 {
    return h(pg(D(1)) + pg(D(a))) + pg(D(b))
}

fn panics() -> i32 {
    var r = 0
    try {
        sum(1, 2)
    } catch {
        say("caught ")
    }

    r += ck("pg1 pg2 ~2 ~1 ", 20)
    try {
        sum(1, 6)
    } catch {
        say("caught ")
    }

    r += ck("pg1 pg6 ~6 ~1 caught ", 21)
    try {
        sum(7, 6)
    } catch {
        say("caught ")
    }

    r += ck("pg7 ~7 caught ", 22)
    try {
        nested(2, 3)
    } catch {
        say("caught ")
    }

    r += ck("pg1 pg2 h3 pg3 ~3 ~2 ~1 ", 23)
    try {
        nested(6, 3)
    } catch {
        say("caught ")
    }

    r += ck("pg1 pg6 ~6 ~1 caught ", 24)
    try {
        nested(2, 6)
    } catch {
        say("caught ")
    }

    r += ck("pg1 pg2 h3 pg6 ~6 ~2 ~1 caught ", 25)
    return r
}

fn leave(n: i32) -> i32 {
    return g(D(1)) + ({ if n == 0 { return h(9) }; g(D(2)) })
}

fn loops() -> i32 {
    var r = 0
    var i = 0
    while i < 3 {
        i += 1
        var x = g(D(i)) + ({ if i == 2 { continue }; if i == 3 { break }; g(D(5)) })
    }

    r += ck("g1 g5 ~5 ~1 g2 ~2 g3 ~3 ", 40)
    leave(1)
    r += ck("g1 g2 ~2 ~1 ", 41)
    leave(0)
    r += ck("g1 h9 ~1 ", 42)
    return r
}

fn main() -> i32 {
    return arms(true, false) + panics() + loops()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
