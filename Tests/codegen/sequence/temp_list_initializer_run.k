// A braced list that is the whole initializer of a variable or a field, whose
// value no block can yield: an array, a slice, an initializer with its type
// left out. Its elements are parts of one statement, so a temporary of one
// element lives until every element is written, the last made first, though
// an element is written through a step of its own (a division). One under an
// arm that did not run is not destroyed, and an exit in the middle destroys
// what was made. An element that reads through a view of a temporary reads it
// while it lives.
// `trace` records each read, body and destructor in the order they run.

import std::io::println

var trace: string = ""
var made:  i32    = 0
var ended: i32    = 0

fn say(const s: string) {
    trace.push_string(s)
}

/// `n` is negative in an object that was moved from: ending one releases
/// nothing, so `made` and `ended` count the releases alone.
class D {
    var n: i32
    var b: [i32; 4]
    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
        made += 1
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n} ")
            ended += 1
        }

        self.b[0] = -100
    }

    fn at(const self) -> *const i32 {
        return &self.b[0]
    }
}

struct Two {
    var a: i32
    var b: i32
}

struct Bad { var n: i32 }

class Built {
    var a: [i32; 2]
    fn Built(self) {
        self.a = [g(D(6)) / n(2), g(D(1))]
        say("body ")
    }
}

interface Numbered {
    fn num(const self) -> i32
    static fn make(n: i32) -> Self
}

extend D impl Numbered {
    fn num(const self) -> i32 {
        return self.n
    }

    static fn make(n: i32) -> Self {
        return D(n)
    }
}

fn g(const d: D) -> i32 {
    say(f"g{d.n} ")
    return d.n
}

fn pg(const d: D) panic(Bad) -> i32 {
    say(f"p{d.n} ")
    if d.n > 5 {
        panic Bad { n: d.n }
    }

    return d.n
}

/// Runs between a temporary and the read of it, on the stack one that ended
/// too early would have left.
fn n(x: i32) -> i32 {
    say(f"n{x} ")
    var fill: [i32; 64] = [-100; 64]
    return x + fill[x as usize] + 100
}

fn rd(p: *const i32, k: i32) -> i32 {
    say("rd ")
    return *p + k
}

fn mk() -> string {
    var s = string()
    for var i = 0; i < 40; ++i {
        s.push('A')
    }

    return s
}

/// Allocates every free block of the size `mk` uses and writes over it.
fn over() -> i32 {
    var all: [string]
    for var i = 0; i < 400; ++i {
        var s = string()
        for var k = 0; k < 40; ++k {
            s.push('Z')
        }

        all.push(s)
    }

    return all.size() as i32
}

/// How many leading bytes of `a` are `A`.
fn count(const a: string, k: i32) -> i32 {
    var r = 0
    for var i: usize = 0; i < a.size(); ++i {
        if a.data()[i] == ('A' as u8) {
            r += 1
        }
    }

    return r + k - 400
}

/// `got` is `want`, the trace is `order`, and each value made was released
/// once.
fn ck(const order: string, got: i32, want: i32, code: i32) -> i32 {
    var seen = trace.copy()
    var ok   = seen == order && got == want && made == ended
    if !ok {
        println(
            f"case {code}: got {got} '{seen}', want {want} '{order}', made {made}, released {ended}",
        )
    }

    trace.clear()
    made  = 0
    ended = 0
    return if (ok) => 0 else => 1
}

var table: [i32; 2] = [count(mk().trim(), over()), count(mk()[0..24], over())]

fn arrays() -> i32 {
    var a: [i32; 2] = [g(D(6)) / n(2), g(D(1))]
    var r           = ck("g6 n2 g1 ~1 ~6 ", a[0] * 10 + a[1], 31, 1)
    var s: [i32;]   = [g(D(6)) / n(2), g(D(1))]
    r += ck("g6 n2 g1 ~1 ~6 ", s[0] * 10 + s[1], 31, 2)
    var m: [[i32; 2]; 2] = [[g(D(6)) / n(2), 1], [g(D(4)) / n(2), g(D(1))]]
    r += ck(
        "g6 n2 g4 n2 g1 ~1 ~4 ~6 ",
        m[0][0] * 100 + m[1][0] * 10 + m[1][1],
        321,
        3,
    )

    var p: Two = { .a: g(D(6)) / n(2), .b: g(D(1)) }
    r += ck("g6 n2 g1 ~1 ~6 ", p.a * 10 + p.b, 31, 4)
    var v: [i32; 2] = [rd(D(3).at(), n(1)), rd(D(4).at(), n(1))]
    r += ck("n1 rd n1 rd ~4 ~3 ", v[0] * 10 + v[1], 45, 5)
    return r
}

fn arms(t: bool) -> i32 {
    var a: [i32; 2] = [(if t => g(D(6)) else => g(D(8))) / n(2), if !t => g(D(1)) else => 5]
    var r            = ck("g6 n2 ~6 ", a[0] * 10 + a[1], 35, 10)
    var b: [bool; 2] = [t && g(D(6)) / n(2) == 3, !t && g(D(4)) / n(2) == 2]
    r += ck("g6 n2 ~6 ", if (b[0] && !b[1]) => 1 else => 0, 1, 11)
    return r
}

fn leave(k: i32) -> i32 {
    var a: [i32; 2] = [g(D(6)) / n(2), ({ if k == 0 { return h(9) }; g(D(1)) })]
    return a[0] + a[1]
}

fn h(x: i32) -> i32 {
    say(f"h{x} ")
    return x
}

fn may(k: i32) panic(Bad) -> i32 {
    var a: [i32; 2] = [pg(D(4)) / n(2), pg(D(k))]
    say("end ")
    return a[0] + a[1]
}

fn exits() -> i32 {
    var x = leave(1)
    var r = ck("g6 n2 g1 ~1 ~6 ", x, 4, 20)
    x = leave(0)
    r += ck("g6 n2 h9 ~6 ", x, 9, 21)
    x = 0
    for var i = 0; i < 2; ++i {
        var a: [i32; 2] = [g(D(6)) / n(2), g(D(1))]
        x += a[0] + a[1]
    }

    r += ck("g6 n2 g1 ~1 ~6 g6 n2 g1 ~1 ~6 ", x, 8, 22)
    try {
        x = may(3)
    } catch {
        x = -1
    }

    r += ck("p4 n2 p3 ~3 ~4 end ", x, 5, 23)
    try {
        x = may(6)
    } catch {
        x = -1
    }

    r += ck("p4 n2 p6 ~6 ~4 ", x, -1, 24)
    return r
}

fn once() -> i32 {
    static s: [i32; 2] = [g(D(6)) / n(2), g(D(1))]
    return s[0] * 10 + s[1]
}

/// `like` gives `T` to infer.
fn <T impl Numbered> generic(const like: T) -> i32 {
    var a: [i32; 2] = [read(T::make(6)) / n(2), read(T::make(1))]
    say("end ")
    return a[0] * 10 + a[1]
}

fn <T impl Numbered> read(const t: T) -> i32 {
    say(f"g{t.num()} ")
    return t.num()
}

fn others() -> i32 {
    var x = once() + once()
    var r = ck("g6 n2 g1 ~1 ~6 ", x, 62, 30)
    {
        var b = Built()
        r += ck("g6 n2 g1 ~1 ~6 body ", b.a[0] * 10 + b.a[1], 31, 31)
    }

    {
        var d = D(9)
        x = generic(d) + generic<D>(d)
    }

    r += ck("g6 n2 g1 ~1 ~6 end g6 n2 g1 ~1 ~6 end ~9 ", x, 62, 32)

    return r
}

fn views() -> i32 {
    var r           = ck("", table[0] * 100 + table[1], 4024, 40)
    var a: [i32; 2] = [count(mk().trim(), over()), count(mk()[0..24], over())]
    r += ck("", a[0] * 100 + a[1], 4024, 41)
    var e: [i32; 3] = [count(mk().trim(), over()); 3]
    r += ck("", e[0] + e[1] + e[2], 120, 42)
    return r
}

fn main() -> i32 {
    return arrays() + arms(true) + exits() + others() + views()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
