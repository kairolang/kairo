// The array behind a slice literal is a temporary of the statement the literal
// is written in. It is made where the literal stands, its elements in the order
// written, and every reader of the slice in that statement sees it whole; at
// the end of the statement its elements are destroyed once, the last made
// first. So in each position a literal can take beside an operand that has to
// run after it, in one inside another, in a generic body, and where an element
// panics. The array of a literal a variable is declared with ends with the
// variable.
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
}

/// Neither copied nor moved: an element is built where it stays.
class Pin {
    var n: i32
    fn Pin(self, n: i32) {
        self.n = n
        made += 1
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
    fn op finally(self) {
        say(f"~{self.n} ")
        ended += 1
        self.n = -100
    }
}

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

fn sum2(const xs: [const D;], k: i32) -> [const D;] {
    say(f"s{k} ")
    return xs
}

fn mid(j: i32, const xs: [const D;], k: i32) -> [const D;] {
    say(f"s{j}{k} ")
    return xs
}

fn last(k: i32, const xs: [const D;]) -> [const D;] {
    say(f"s{k} ")
    return xs
}

fn val(xs: [const D;], k: i32) -> [const D;] {
    say(f"s{k} ")
    return xs
}

fn f0(const xs: [const D;]) -> i32 {
    say("f ")
    return xs[0].n * 100 + xs[0].b[0]
}

fn two(const a: [const D;], const b: [const D;]) -> i32 {
    say("t ")
    return a[0].b[0] * 10 + b[0].b[0]
}

fn pins(const xs: [const Pin;], k: i32) -> [const Pin;] {
    say(f"s{k} ")
    return xs
}

fn p0(const xs: [const Pin;]) -> i32 {
    say("f ")
    return xs[0].n
}

fn rows(const xs: [const [const D;];], k: i32) -> [const D;] {
    say(f"s{k} ")
    return xs[1]
}

fn head(xs: [const i32;], k: i32) -> [const i32;] {
    return xs
}

fn i0(xs: [const i32;], k: i32) -> i32 {
    return xs[0] + k
}

struct Bad { var n: i32 }

fn pn(x: i32) panic(Bad) -> i32 {
    say(f"n{x} ")
    if x > 5 {
        panic Bad { n: x }
    }

    return x
}

fn <T> g1(const xs: [const T;], k: i32) -> [const T;] {
    return xs
}

fn <T> gi(const xs: [const T;], k: i32) -> i32 {
    say(f"g{xs.size()} ")
    return k
}

fn <T> pair(@move a: T, @move b: T) -> i32 {
    return gi<T>(g1<T>([a, b], n(3)), n(4))
}

/// One statement: `order` is what ran, `got` what it computed; everything
/// made was released.
fn ck(const order: string, got: i32, want: i32, const code: string) -> i32 {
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

class Look {
    var p: *const D
    var k: i32
    fn Look(self, const xs: [const D;], k: i32) {
        self.p = &xs[0]
        self.k = k
    }

    fn at(const self) -> i32 {
        say("f ")
        return self.p->b[0]
    }
}

class Base {
    var v: i32
    fn Base(self, const xs: [const D;]) {
        self.v = f0(xs)
    }
}

class Kid derives Base {
    fn Kid(self) {
        Base::Base(self, sum2([D(1), D(2)], n(3)))
        say("body ")
    }
}

class Sum {
    var k: i32
    fn Sum(self, k: i32) {
        self.k = k
    }

    fn op +(const self, const xs: [const D;]) -> *const D {
        say(f"+{self.k} ")
        return &xs[0]
    }
}

fn pd(const d: *const D, k: i32) -> i32 {
    say("f ")
    return d->b[0] + k
}

extend <T> [T;] {
    fn pick(self, k: i32) -> *const T {
        say(f"p{k} ")
        return &self[0]
    }
}

var glob: i32 = f0(sum2([D(1), D(2)], n(3)))

fn main() -> i32 {
    var r = ck("n3 s3 f ~2 ~1 ", glob, 101, "global")
    var x = f0(sum2([D(1), D(2)], n(3)))
    r += ck("n3 s3 f ~2 ~1 ", x, 101, "first")
    x = f0(mid(n(1), [D(1), D(2)], n(3)))
    r += ck("n1 n3 s13 f ~2 ~1 ", x, 101, "middle")
    x = f0(last(n(3), [D(1), D(2)]))
    r += ck("n3 s3 f ~2 ~1 ", x, 101, "last")
    x = f0(val([D(1), D(2)], n(3)))
    r += ck("n3 s3 f ~2 ~1 ", x, 101, "by value")
    x = f0(sum2(k: n(3), xs: [D(1), D(2)]))
    r += ck("n3 s3 f ~2 ~1 ", x, 101, "named")
    x = f0(sum2(sum2([D(1), D(2)], n(3)), n(4)))
    r += ck("n3 s3 n4 s4 f ~2 ~1 ", x, 101, "deep")
    x = two(sum2([D(1), D(2)], n(3)), sum2([D(4), D(5)], n(6)))
    r += ck("n3 s3 n6 s6 t ~5 ~4 ~2 ~1 ", x, 14, "two literals")
    x = f0(sum2([D(n(1)), D(n(2))], n(3)))
    r += ck("n1 n2 n3 s3 f ~2 ~1 ", x, 101, "ordered elements")
    x = Look([D(1), D(2)], n(3)).at()
    r += ck("n3 f ~2 ~1 ", x, 1, "constructor")
    x = Kid().v
    r += ck("n3 s3 f ~2 ~1 body ", x, 101, "base")
    x = pd(Sum(n(5)) + [D(1), D(2)], n(3))
    r += ck("n5 +5 n3 f ~2 ~1 ", x, 4, "operand")
    var t = f"{f0(sum2([D(1), D(2)], n(3)))}"
    r += ck("n3 s3 f ~2 ~1 ", if (t == "101") => 101 else => 0, 101, "f-string")
    x = p0(pins([Pin(1), Pin(2)], n(3)))
    r += ck("n3 s3 f ~2 ~1 ", x, 1, "in place")
    x = f0(rows([[D(1), D(2)], [D(4)]], n(3)))
    r += ck("n3 s3 f ~4 ~2 ~1 ", x, 404, "nested")
    x = 0
    for const d in sum2([D(1), D(2)], n(3)) {
        say("b ")
        x += d.b[0]
    }

    r += ck("n3 s3 b b ~2 ~1 ", x, 3, "for")
    if f0(sum2([D(1), D(2)], n(3))) == 101 {
        say("body ")
    }

    r += ck("n3 s3 f ~2 ~1 body ", 0, 0, "if")
    x = if (r >= 0) => (f0(sum2([D(1), D(2)], n(3)))) else => f0(sum2([D(4)], n(5)))
    r += ck("n3 s3 f ~2 ~1 ", x, 101, "arm")
    x = i0(head([n(1), 2], n(3)), n(4))
    r += ck("n1 n3 n4 ", x, 5, "ints")
    x = gi<D>(g1<D>([D(1), D(2)], n(3)), n(4))
    r += ck("n3 n4 g2 ~2 ~1 ", x, 4, "generic call")
    x = pair(D(1), D(2))
    r += ck("n3 n4 g2 ~2 ~1 ", x, 4, "generic body")
    x = pair(1, 2)
    r += ck("n3 n4 g2 ", x, 4, "generic body of i32")
    var xs: [i32; 2] = [f0(sum2([D(1), D(2)], n(3))), n(4)]
    r += ck("n3 s3 f n4 ~2 ~1 ", xs[0] + xs[1], 105, "element of an array")
    if true {
        var ds: [const D;] = [D(1), D(n(2))]
        x = f0(sum2(ds, n(3)))
    }

    r += ck("n2 n3 s3 f ~2 ~1 ", x, 101, "variable")
    for var k = 3; k < 10; k += 5 {
        try {
            x = f0(sum2([D(1), D(2)], pn(k)))
        } catch {
            x = -1
        }

        r += if (k == 3) => (ck("n3 s3 f ~2 ~1 ", x, 101, "no panic after"))
             else => ck("n8 ~2 ~1 ", x, -1, "panic after")
        try {
            x = f0(sum2([D(1), D(pn(k))], n(2)))
        } catch {
            x = -1
        }

        r += if (k == 3) => (ck("n3 n2 s2 f ~3 ~1 ", x, 101, "no panic inside"))
             else => ck("n8 ~1 ", x, -1, "panic inside")
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
