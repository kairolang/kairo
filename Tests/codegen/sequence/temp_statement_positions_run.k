// Where a temporary of a statement ends, for each statement and each place in
// it that is lowered through steps of its own: a division, a compound store, a
// step of an element, a list built element by element, the arms of `try`. None
// of those steps ends a temporary; the statement does. A `match` keeps the
// temporaries of its subject to its end and a `for` header until the loop
// ends, on every way out of them. An initializer of a field, a static local or
// a constructor's field is a statement of its own.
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

    fn all(const self) -> [const i32;] {
        return self.b
    }

    fn opt(const self) -> *const i32? {
        return &self.b[0]
    }

    fn cursor(const self) -> Cursor {
        return Cursor(self.b)
    }

    fn reader(const self) -> Reader {
        return Reader { p: &self.b[0] }
    }
}

class Cursor {
    var s: [const i32;]
    var i: usize        = 0
    fn Cursor(self, s: [const i32;]) {
        self.s = s
    }

    fn step(self) -> i32 {
        self.i += 1
        return self.s[self.i - 1]
    }
}

struct Reader { var p: *const i32 }

struct Bad { var n: i32 }

struct Two {
    var a: i32
    var b: i32
}

enum Pay {
    Both { a: i32, b: i32 },
    None
}

struct Defaults {
    var a: i32 = g(D(6)) / n(2)
}

class Built {
    var a: i32
    fn Built(self) {
        self.a = g(D(6)) / n(2)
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

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

fn add(a: i32, b: i32 = g(D(2))) -> i32 {
    say("add ")
    return a + b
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

fn stores() -> i32 {
    var r = 0
    var x = 1
    x += g(D(6)) / n(2)
    r += ck("g6 n2 ~6 ", x, 4, 1)
    x = g(D(7)) % n(4)
    r += ck("g7 n4 ~7 ", x, 3, 2)
    var xs: [i32; 3] = [1, 2, 3]
    xs[g(D(1))] += g(D(2))
    r += ck("g1 g2 ~2 ~1 ", xs[1], 4, 3)
    xs[g(D(1))] /= g(D(2))
    r += ck("g1 g2 ~2 ~1 ", xs[1], 2, 4)
    xs[g(D(1))]++
    r += ck("g1 ~1 ", xs[1], 3, 5)
    x = xs[g(D(1))]++ + n(1)
    r += ck("g1 n1 ~1 ", x, 4, 6)
    return r + (if (xs[1] == 4) => 0 else => 1)
}

fn lists() -> i32 {
    var v: [i32]    = [g(D(1)), g(D(2)), n(3)]
    var r           = ck("g1 g2 n3 ~2 ~1 ", v[0] + v[1], 3, 10)
    var a: [i32; 2] = [g(D(1)), g(D(2))]
    r += ck("g1 g2 ~2 ~1 ", a[0] + a[1], 3, 11)
    var t = (g(D(1)), g(D(2)))
    r += ck("g1 g2 ~2 ~1 ", t.0 + t.1, 3, 12)
    var s = Two { b: g(D(2)), a: g(D(1)) }
    r += ck("g2 g1 ~1 ~2 ", s.a * 10 + s.b, 12, 13)
    var p = Pay::Both { b: g(D(2)), a: g(D(1)) }
    r += ck("g2 g1 ~1 ~2 ", 0, 0, 14)
    v.push(g(D(4)) / n(2))
    r += ck("g4 n2 ~4 ", v[3], 2, 15)
    return r
}

fn matches() -> i32 {
    var r = 0
    var x = 0
    match g(D(4)) {
        case 4 {
            say("arm ")
            x = 1
        }
        default { }
    }

    r += ck("g4 arm ~4 ", x, 1, 20)
    match D(4).at() {
        case var p {
            say("arm ")
            x = *p
        }
    }

    r += ck("arm ~4 ", x, 4, 21)
    match D(4).opt() {
        case null { x = 0 }
        case var p {
            say("arm ")
            x = *p
        }
    }

    r += ck("arm ~4 ", x, 4, 22)
    match (g(D(1)), g(D(2))) {
        case (1, var b) {
            say("arm ")
            x = b
        }
        default { }
    }

    r += ck("g1 g2 arm ~2 ~1 ", x, 2, 23)
    x = match g(D(4)) { case 4 => n(5)  default => 0 }
    r += ck("g4 n5 ~4 ", x, 5, 24)
    return r
}

fn leave() -> i32 {
    match g(D(4)) {
        case 4  { return n(1) }
        default { return 0 }
    }
}

fn exits() -> i32 {
    var r = 0
    var x = leave()
    r += ck("g4 n1 ~4 ", x, 1, 30)
    for var i = 1; i < 4; ++i {
        match g(D(i)) {
            case 1  { continue }
            case 2  { break }
            default { say("no ") }
        }
    }

    r += ck("g1 ~1 g2 ~2 ", 0, 0, 31)
    for i in 0..g(D(3)) {
        say("body ")
        if i == 1 {
            break
        }
    }

    r += ck("g3 body body ~3 ", 0, 0, 32)
    return r
}

fn loops() -> i32 {
    var r = 0
    var x = 0
    for v in D(4).all() {
        say("b ")
        x += v
    }

    r += ck("b b b b ~4 ", x, 16, 40)
    x = 0
    for var i = g(D(4)) / n(2); i > 0; --i {
        say("b ")
        x += i
    }

    r += ck("g4 n2 b b ~4 ", x, 3, 41)
    x = 0
    while g(D(6)) / n(2) > x {
        say("b ")
        x += 2
    }

    r += ck("g6 n2 ~6 b g6 n2 ~6 b g6 n2 ~6 ", x, 4, 43)
    if g(D(6)) / n(2) == 3 {
        say("b ")
    }

    r += ck("g6 n2 ~6 b ", 0, 0, 44)
    return r
}

fn tries() -> i32 {
    var x = (try pg(D(2)) catch => 0) + g(D(3))
    var r = ck("p2 g3 ~3 ~2 ", x, 5, 50)
    x = (try pg(D(6)) catch => g(D(4))) + g(D(3))
    r += ck("p6 g4 g3 ~3 ~4 ~6 ", x, 7, 51)
    return r
}

fn refuse() panic(Bad) {
    panic Bad { n: g(D(6)) / g(D(2)) }
}

fn payload() -> i32 {
    var x = 0
    try {
        refuse()
    } catch e: Bad {
        say("caught ")
        x = e.n
    }

    return ck("g6 g2 ~2 ~6 caught ", x, 3, 55)
}

fn once() -> i32 {
    static s: i32 = g(D(6)) / n(2)
    return s
}

fn others() -> i32 {
    var x = once() + once()
    var r = ck("g6 n2 ~6 ", x, 6, 60)
    x = Defaults{}.a
    r += ck("g6 n2 ~6 ", x, 3, 61)
    x = Built().a
    r += ck("g6 n2 ~6 body ", x, 3, 62)
    var f = fn (k: i32) -> i32 { return g(D(k)) / n(2) }
    x = f(6)
    r += ck("g6 n2 ~6 ", x, 3, 63)
    x = add(g(D(1)))
    r += ck("g1 g2 ~2 add ~1 ", x, 3, 64)
    assert g(D(6)) / n(2) == 3, "three"
    r += ck("g6 n2 ~6 ", 0, 0, 65)
    return r
}

fn <T impl Numbered> read(const t: T) -> i32 {
    say(f"g{t.num()} ")
    return t.num()
}

/// `like` gives `T` to infer.
fn <T impl Numbered> generic(const like: T) -> i32 {
    var x = 1
    x += read(T::make(6)) / n(2)
    say("end ")
    match read(T::make(4)) {
        case 4  { say("arm ") }
        default { }
    }

    for var i = read(T::make(4)) / n(2); i > 0; --i {
        say("b ")
    }

    return x
}

fn generics() -> i32 {
    var want = "g6 n2 ~6 end g4 arm ~4 g4 n2 b b ~4 "
    var x    = 0
    {
        var d = D(9)
        x = generic(d)
        x += generic<D>(d)
        say("| ")
    }

    return ck(f"{want}{want}| ~9 ", x, 8, 70)
}

fn main() -> i32 {
    var r = stores() + lists() + matches() + exits() + loops()
    r += tries() + payload() + others() + generics()
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
