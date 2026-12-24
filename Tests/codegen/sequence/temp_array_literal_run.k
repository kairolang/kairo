// An array literal that is only borrowed in place, by a `const` array
// parameter, by the slice a method or a slice parameter sees, by the base of a
// subscript, is a temporary of the statement like any other value: made where
// it stands, before every operand written after it, and destroyed at the end
// of the statement, its last element first. One written `[x; N]` runs `x` for
// each element ahead of the operands after it.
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

fn n(x: i32) -> i32 {
    say(f"n{x} ")
    return x
}

fn arr(const xs: [D; 2], k: i32) -> *const D {
    say(f"a{k} ")
    return &xs[0]
}

fn pd(const d: *const D, k: i32) -> i32 {
    say("f ")
    return d->b[0] + k
}

fn sum2(const xs: [const D;], k: i32) -> [const D;] {
    say(f"s{k} ")
    return xs
}

fn last(k: i32, const xs: [const D;]) -> [const D;] {
    say(f"s{k} ")
    return xs
}

fn f0(const xs: [const D;]) -> i32 {
    say("f ")
    return xs[0].n * 100 + xs[0].b[0]
}

fn all(const xs: [const i32;], k: i32) -> i32 {
    return xs[0] + xs[1] + xs[2] + k
}

extend <T> [T;] {
    fn pick(self, k: i32) -> *const T {
        say(f"p{k} ")
        return &self[0]
    }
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

fn main() -> i32 {
    var r = 0
    var x = pd([D(1), D(2)].pick(n(3)), n(4))
    r += ck("n3 p3 n4 f ~2 ~1 ", x, 5, "receiver")
    x = pd([D(1), D(2)].pick(3), n(4))
    r += ck("p3 n4 f ~2 ~1 ", x, 5, "receiver, no other effect")
    x = *[n(1), n(2)].pick(n(3)) + n(4)
    r += ck("n1 n2 n3 p3 n4 ", x, 5, "receiver of ints")
    x = pd(arr([D(1), D(2)], n(3)), n(4))
    r += ck("n3 a3 n4 f ~2 ~1 ", x, 5, "array parameter")
    x = pd(arr([D(1), D(2)], 3), n(4))
    r += ck("a3 n4 f ~2 ~1 ", x, 5, "array parameter, no other effect")
    x = [D(4), D(5)][n(0)].n + n(1)
    r += ck("n0 n1 ~5 ~4 ", x, 5, "subscript")
    x = f0(sum2([D(5); 3], 4))
    r += ck("s4 f ~5 ~5 ~5 ", x, 505, "repeat")
    x = f0(sum2([D(n(5)); 3], n(3)))
    r += ck("n5 n5 n5 n3 s3 f ~5 ~5 ~5 ", x, 505, "repeat first")
    x = f0(last(n(3), [D(5); 3]))
    r += ck("n3 s3 f ~5 ~5 ~5 ", x, 505, "repeat last")
    x = f0(sum2(k: n(3), xs: [D(5); 3]))
    r += ck("n3 s3 f ~5 ~5 ~5 ", x, 505, "repeat, named")
    x = all([n(5); 3], n(3))
    r += ck("n5 n5 n5 n3 ", x, 18, "repeat of ints")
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
