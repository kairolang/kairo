// A value with more to it than a number, written behind the expansion of a pack
// (`f(xs..., d)`), is passed as the parameter it reaches takes it: a `const`
// one refers to it, a `@move` one and one by value take it over, a nullable one
// wraps it. Where a parameter has a default only the instance knows which one
// that is

import std::io::println

class D {
    pub var n: i32
    fn D(self, n: i32) {
        self.n = n
    }

    @move
    fn D(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }
}

class V {
    var q: i64
    fn V(self) {
        self.q = 1000
    }

    fn read(const self, a: i64, b: i64, const c: D) -> i64 {
        return self.q + a * 100 + b * 10 + c.n as i64
    }
}

fn read(a: i64, b: i64, const c: D) -> i64 {
    return a * 100 + b * 10 + c.n as i64
}

fn take(a: i64, b: i64, @move c: D) -> i64 {
    return a * 100 + b * 10 + c.n as i64
}

fn keep(a: i64, b: i64, c: D) -> i64 {
    return a * 100 + b * 10 + c.n as i64
}

fn length(a: i64, b: i64, c: string) -> usize {
    return c.size()
}

fn maybe(a: i64, b: i64, c: i64?) -> i64 {
    return c ?? 5
}

fn beside(a: i64, const b: D?, const c: D) -> i64 {
    return a * 100 + c.n as i64
}

fn made(n: i32) -> D {
    return D(n)
}

fn defaulted(a: i64, const c: D, k: i64 = 5) -> i64 {
    return a * 100 + (c.n as i64) * 10 + k
}

fn defaulted_null(a: i64, c: i64?, k: i64 = 5) -> i64 {
    return a * 100 + (c ?? 9) * 10 + k
}

// The argument is live after a call that only reads it
fn <...X> reads(...xs: X) -> i64 {
    var d = D(3)
    return read(xs..., d) * 10 + d.n as i64
}

fn <...X> reads_by_method(...xs: X) -> i64 {
    var v = V()
    var d = D(4)
    var r = V::read(v, xs..., d) + v.read(xs..., d)
    return r * 10 + d.n as i64
}

fn <...X> takes(...xs: X) -> i64 {
    var d = D(5)
    return take(xs..., d)
}

fn <...X> keeps(...xs: X) -> i64 {
    var d = D(6)
    return keep(xs..., d)
}

fn <...X> text(...xs: X) -> usize {
    var s = "abcd"
    return length(xs..., s)
}

fn <...X> null_or_not(...xs: X) -> i64 {
    var z: i64? = null
    var w: i64  = 8
    return maybe(xs..., z) * 10 + maybe(xs..., w)
}

fn <...X> of_call(...xs: X) -> i64 {
    return beside(xs..., made(7))
}

fn <...X> with_default(...xs: X) -> i64 {
    var d = D(7)
    return defaulted(xs..., d)
}

fn <...X> with_null_default(...xs: X) -> i64 {
    var z: i64 = 4
    return defaulted_null(xs..., z)
}

fn main() -> i32 {
    // CHECK: 1233
    println(f"{reads(1 as i64, 2 as i64)}")
    // CHECK-NEXT: 22484
    println(f"{reads_by_method(1 as i64, 2 as i64)}")
    // CHECK-NEXT: 125
    println(f"{takes(1 as i64, 2 as i64)}")
    // CHECK-NEXT: 126
    println(f"{keeps(1 as i64, 2 as i64)}")
    // CHECK-NEXT: 4
    println(f"{text(1 as i64, 2 as i64)}")
    // CHECK-NEXT: 58
    println(f"{null_or_not(1 as i64, 2 as i64)}")
    var q: D? = D(2)
    // CHECK-NEXT: 107
    println(f"{of_call(1 as i64, q)}")
    // CHECK-NEXT: 175
    println(f"{with_default(1 as i64)}")
    // CHECK-NEXT: 145
    println(f"{with_null_default(1 as i64)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
