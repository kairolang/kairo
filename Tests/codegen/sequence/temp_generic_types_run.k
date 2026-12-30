// In a generic body, a temporary whose type names a parameter (`T?`, a member
// type, a tuple of one) lives to the end of its statement, and so does one
// passed to a parameter written after a pack.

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

interface Mk {
    static fn make(n: i32) -> Self
    fn addr(const self) -> *const i32
}

extend D impl Mk {
    static fn make(n: i32) -> Self {
        return D(n)
    }

    fn addr(const self) -> *const i32 {
        return &self.b[0]
    }
}

/// An `i32` has no destructor, so nothing marks the end of one.
extend i32 impl Mk {
    static fn make(n: i32) -> Self {
        return n
    }

    fn addr(const self) -> *const i32 {
        return &seven
    }
}

var seven: i32 = 7

fn rd(p: *const i32, k: i32) -> i32 {
    return *p
}

fn <T impl Mk> opt(k: i32) -> T? {
    return T::make(k)
}

fn <T impl Mk> of(const o: T?) -> *const i32 {
    if o != null {
        return o.addr()
    }

    return &seven
}

fn <T impl Mk> nullable() -> i32 {
    return rd(of<T>(opt<T>(1)), n(2))
}

fn <T impl Mk> two(k: i32) -> (T, i32) {
    return (T::make(k), k)
}

fn <T impl Mk> left(const t: (T, i32)) -> *const i32 {
    return t.0.addr()
}

fn <T impl Mk> tuple() -> i32 {
    return rd(left<T>(two<T>(3)), n(4))
}

interface Src {
    type Item impl Mk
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

fn <T impl Mk> part(const t: T) -> *const i32 {
    return t.addr()
}

fn <S impl Src> member(const s: S) -> i32 {
    return rd(s.mk(1).addr(), n(2)) * 10 + rd(part(s.mk(3)), n(4))
}

fn <...T> after(const ...a: T, const d: D, k: i32) -> [const i32;] {
    say(f"k{k} ")
    return d.all()
}

fn main() -> i32 {
    var r = ck("n2 ~1 ", nullable<D>(), 1, 1)
    r += ck("n2 ", nullable<i32>(), 7, 2)
    r += ck("n4 ~3 ", tuple<D>(), 3, 3)
    r += ck("n2 n4 ~3 ~1 ", member(Maker { k: 0 }), 13, 4)

    var x = head(after(1, 2, d: D(3), k: 4), n(5))
    r += ck("k4 n5 ~3 ", x, 3, 5)
    x = head(after(d: D(3), k: 0), n(5))
    r += ck("k0 n5 ~3 ", x, 3, 6)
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
