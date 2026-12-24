// Every statement ends the temporaries it makes, at its own end: the place of
// an assignment in a constructor, the header of a `for` whose iterable is
// lowered ahead of it, a yielded value, a value built field by field, and the
// first value of a `thread` variable. Each reads through the temporary after a
// second operand has been evaluated.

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

/// Assigns through a place that reads a temporary.
class Place {
    var v: [i32; 4]
    fn Place(self) {
        self.v                                        = [0, 0, 0, 0]
        self.v[(head(D(1).all(), n(2)) & 3) as usize] = 5
        say("| ")

        var a = [0, 0, 0, 0]
        a[(head(D(3).all(), n(4)) & 3) as usize] = head(D(2).all(), n(5))
        self.v[2]                                = a[3]
        say("| ")
        self.v[0] = head(D(6).all(), n(7)) + n(8)
    }
}

var none: [i32; 1] = [77]

fn opt(k: i32) -> D? {
    return D(k)
}

fn of(const o: D?) -> [const i32;] {
    if o != null {
        return o.all()
    }

    return none
}

class <T> Cell {
    var v:   T
    var tag: [i32; 2] = [5, 5]
    fn Cell(self, v: T) {
        self.v = v
    }

    fn op finally(self) {
        say("~C ")
        self.tag[0] = -100
    }

    fn all(const self) -> [const i32;] {
        return self.tag
    }
}

fn <T> cell(v: T) -> Cell<T> {
    return Cell<T>(v)
}

/// The iterable's calls are lifted ahead of the loop, one local each.
fn <T> loops(v: T) -> i32 {
    var r = 0
    for i in view(view(cell(v).all(), n(1)), n(2)) {
        say("b ")
        r += i
    }

    return r
}

fn walk() -> yield [const i32;] {
    yield view(D(1).all(), n(2))
    say("| ")
    yield view(view(D(3).all(), n(4)), n(5))
}

/// Neither copied nor moved, so a literal that names `Late`'s fields out of
/// order builds each in its place.
class Pin {
    var a: i32
    fn Pin(self) {
        self.a = 0
    }

    fn Pin(self, a: i32, const d: D) {
        self.a = a * 10 + d.n
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct Late {
    var a: i32
    var m: Pin
}

fn <T impl Src> late(const t: T) -> i32 {
    var h = Late { m: Pin(at(t.mk(1).addr(), n(4)), D(2)), a: g(D(3)) }
    say("| ")
    return h.m.a * 10 + h.a
}

interface Addr {
    fn addr(const self) -> *const i32
}

extend D impl Addr {
    fn addr(const self) -> *const i32 {
        return &self.b[0]
    }
}

interface Src {
    type Item impl Addr
    fn mk(const self, k: i32) -> Self::Item
}

struct Maker {
    var k: i32
}

extend Maker impl Src {
    type Item = D
    fn mk(const self, k: i32) -> D {
        return D(k)
    }
}

fn at(p: *const i32, k: i32) -> i32 {
    return *p
}

var whole = Late { m: Pin(head(D(1).all(), n(4)), D(2)), a: g(D(3)) }

fn local() -> i32 {
    var h = Late { m: Pin(head(D(1).all(), n(4)), D(2)), a: g(D(3)) }
    say("| ")
    return h.m.a * 10 + h.a
}

/// The value of a call that returns `void` is an argument like any other.
fn see(const d: D, k: i32) {
    say(f"see{d.n} ")
}

fn <T> took(t: T, k: i32) -> i32 {
    return k
}

fn held() -> i32 {
    thread a: i32 = head(D(1).all(), n(2))
    say("| ")
    return a
}

fn main() -> i32 {
    var r = ck("n4 g3 ~3 ~2 ~1 ", whole.m.a * 10 + whole.a, 123, 1)
    var p = Place()
    r += ck(
        "n2 ~1 | n4 n5 ~2 ~3 | n7 n8 ~6 ",
        p.v[1] * 100 + p.v[2] * 10 + p.v[0],
        534,
        2,
    )

    var s = 0
    for i in view(of(opt(1)), n(2)) {
        say("b ")
        s = i
        break
    }

    r += ck("n2 b ~1 ", s, 1, 3)
    r += ck("n1 n2 b b ~C ", loops(4), 10, 4)

    s = 0
    for v in walk() {
        say("b ")
        s = s * 10 + v[0]
    }

    r += ck("n2 b ~1 | n4 n5 b ~3 ", s, 13, 5)

    r += ck("n4 g3 ~3 ~2 ~1 | ", local(), 123, 6)
    r += ck("n4 g3 ~3 ~2 ~1 | ", late(Maker { k: 0 }), 123, 7)
    r += ck("n2 ~1 | ", held(), 1, 8)
    r += ck("| ", held(), 1, 9)

    s = took(see(D(1), n(2)), n(3)) + g(D(4))
    r += ck("n2 see1 n3 g4 ~4 ~1 ", s, 7, 10)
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
