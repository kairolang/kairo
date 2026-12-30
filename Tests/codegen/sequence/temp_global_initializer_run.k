// The initializer of a global is a statement: a temporary it makes ends with
// it, the last made first, and once. `trace` is a number with a constant
// initializer, so it is set before any global that runs code: a read adds its
// object's digit, a destructor the digit and 5.

import std::io::println

var trace: i64 = 0
var made:  i32 = 0
var ended: i32 = 0

fn say(k: i32) {
    trace = trace * 10 + (k as i64)
}

/// The trace so far, which the next global starts again from 0.
fn take() -> i64 {
    var t = trace
    trace = 0
    return t
}

class D {
    var n: i32
    var b: [i32; 2]
    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n]
        made += 1
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(self.n + 5)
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

fn g(const d: D) -> i32 {
    say(d.n)
    return d.n
}

fn n(x: i32) -> i32 {
    say(x)
    return x
}

fn rd(p: *const i32, k: i32) -> i32 {
    return *p + k
}

var sum:       i32 = g(D(1)) + g(D(2))
var sum_order: i64 = take()

var part:       i32 = g(D(4)) / n(2)
var part_order: i64 = take()

const held:       i32 = rd(D(3).at(), n(1))
const held_order: i64 = take()

var pair:       Two = Two { b: g(D(2)), a: g(D(1)) }
var pair_order: i64 = take()

var arm:       i32 = (if (part == 2) => g(D(1)) else => g(D(2))) + n(3)
var arm_order: i64 = take()

fn ck(what: string, got: i32, want: i32, order: i64, want_order: i64) -> i32 {
    if got == want && order == want_order {
        return 0
    }

    println(f"{what}: got {got} {order}, want {want} {want_order}")
    return 1
}

fn main() -> i32 {
    var r = ck("sum", sum, 3, sum_order, 1276)
    r += ck("division", part, 2, part_order, 429)
    r += ck("pointer", held, 4, held_order, 18)
    r += ck("initializer", pair.a * 10 + pair.b, 12, pair_order, 2167)
    r += ck("arm", arm, 4, arm_order, 136)
    return r + ck("releases", made, ended, 0, 0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
