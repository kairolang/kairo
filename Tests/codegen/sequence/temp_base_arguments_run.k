// The arguments of a base initializer (`Base::Base(self, ...)`) can point into
// temporaries they make: those live until the base is built, however the
// argument is lowered, and end there, last made first, before the next base
// and before the constructor's own statements.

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

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

fn g(const d: D) -> i32 {
    say(f"g{d.n} ")
    return d.n
}

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

/// The value read is -100 when the temporary behind `s` has ended.
fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn view(s: [const i32;], k: i32) -> [const i32;] {
    return s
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

struct Refused { var n: i32 }

fn pd(k: i32) panic(Refused) -> D {
    if k > 5 {
        panic Refused { n: k }
    }

    return D(k)
}

fn at(const d: D, k: i32) -> *const i32 {
    return &d.b[0]
}

class Seen {
    var a: i32
    fn Seen(self, s: [const i32;], k: i32) {
        self.a = s[0] * 10 + k
        say("seen ")
    }
}

class Count {
    var c: i32
    fn Count(self, x: i32, const y: i32) {
        self.c = x * 10 + y
        say("count ")
    }
}

class Total {
    var t: i32
    fn Total(self, s: [const i32;]) {
        self.t = 0
        for v in s {
            self.t = self.t * 10 + v
        }

        say("total ")
    }
}

/// The number of 'a's in `s`, which another buffer holds none of once the
/// one behind `s` was released.
fn count(const s: string) -> i32 {
    var other = many('b')
    var k     = 0
    for var i: usize = 0; i < s.size(); ++i {
        if s.data()[i] == 'a' as u8 {
            k += 1
        }
    }

    return k + other.size() as i32
}

fn many(c: char) -> string {
    var s = string()
    for var i = 0; i < 40; ++i {
        s.push(c)
    }

    return s
}

class Text {
    var w: i32
    fn Text(self, const s: string) {
        self.w = count(s)
    }
}

class Owned {
    var o: i32
    fn Owned(self, @move s: string) {
        self.o = count(s)
    }
}

class Texts derives Text, Owned {
    fn Texts(self) {
        Text::Text(self, many('a')[0..24])
        Owned::Owned(self, many('a')[0..30])
    }
}

class Views derives Seen {
    var q: i32
    fn Views(self) {
        Seen::Seen(self, view(D(1).all(), n(2)), n(3))
        self.q = g(D(4))
    }
}

class Arms derives Seen {
    fn Arms(self, t: bool) {
        Seen::Seen(
            self,
            view(if t => D(1).all() else => D(2).all(), n(3)),
            head(view(D(4).all(), n(5)), n(6)),
        )

        say("body ")
    }
}

class Tries derives Seen {
    fn Tries(self, k: i32) {
        Seen::Seen(self, view((try pd(k) catch => D(3)).all(), n(4)), n(5))
        say("body ")
    }
}

class Places derives Count {
    fn Places(self) {
        Count::Count(self, *at(D(1), n(2)), *at(D(3), n(4)))
        say("body ")
    }
}

class Sums derives Count {
    fn Sums(self) {
        Count::Count(self, g(D(1)) + g(D(2)), g(D(6)) / n(2))
        say("body ")
    }
}

class Lists derives Total {
    fn Lists(self) {
        Total::Total(self, [head(D(1).all(), n(2)), 5, g(D(3)) / n(1)])
        say("body ")
    }
}

class Both derives Seen, Count {
    fn Both(self) {
        Seen::Seen(self, view(D(1).all(), n(2)), 3)
        Count::Count(self, head(view(D(4).all(), n(5)), 0), 6)
    }
}

interface Numbered {
    static fn make(n: i32) -> Self
    fn nums(const self) -> [const i32;]
}

extend D impl Numbered {
    static fn make(n: i32) -> Self {
        return D(n)
    }

    fn nums(const self) -> [const i32;] {
        return self.b
    }
}

class <T impl Numbered> Of derives Seen {
    fn Of(self, k: i32) {
        Seen::Seen(self, view(T::make(k).nums(), n(2)), n(3))
        say("body ")
    }
}

fn main() -> i32 {
    var r = 0
    r += ck("n2 n3 seen ~1 g4 ~4 ", Views().a, 13, 1)
    r += ck("n3 n5 n6 seen ~4 ~1 body ", Arms(true).a, 14, 2)
    r += ck("n3 n5 n6 seen ~4 ~2 body ", Arms(false).a, 24, 3)
    r += ck("n4 n5 seen ~1 body ", Tries(1).a, 15, 4)
    r += ck("n4 n5 seen ~3 body ", Tries(6).a, 35, 5)
    r += ck("n2 n4 count ~3 ~1 body ", Places().c, 13, 6)
    r += ck("g1 g2 g6 n2 count ~6 ~2 ~1 body ", Sums().c, 33, 7)
    r += ck("n2 g3 n1 total ~3 ~1 body ", Lists().t, 153, 8)
    var b = Both()
    r += ck("n2 seen ~1 n5 count ~4 ", b.a * 100 + b.c, 1346, 9)
    r += ck("n2 n3 seen ~7 body ", Of<D>(7).a, 73, 10)
    var t = Texts()
    r += ck("", t.w * 100 + t.o, 6470, 11)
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
