// Two temporaries in one call: each is destroyed once. A temporary of a class
// with a '@move' is followed by a plain value or taken by an operator, and is
// not moved. A copyable class is built and destroyed in pairs: a call, a
// method and named arguments.

import std::io::println

var made:   i32 = 0
var moved:  i32 = 0
var ended:  i32 = 0
var shells: i32 = 0 // destructors run on a moved-from object

class M {
    var n: i32
    fn M(self, n: i32) {
        self.n = n
        made += 1
    }

    @move fn M(self, other: Self) {
        self.n  = other.n
        other.n = 0
        moved += 1
    }

    fn op finally(self) {
        if self.n == 0 {
            shells += 1
        } else {
            ended += 1
        }

        self.n = 0
    }

    fn op + (const self, const o: Self) -> i32 {
        return self.n + o.n
    }
}

class C {
    var n: i32
    fn C(self, n: i32) {
        self.n = n
        made += 1
    }

    @copy fn C(self, const other: Self) {
        self.n = other.n
        made += 1
    }

    fn op finally(self) {
        ended += 1
    }
}

fn m(n: i32) -> M {
    return M(n)
}

fn c(n: i32) -> C {
    return C(n)
}

fn seven() -> i32 {
    made += 0
    return 7
}

fn one(a: M, x: i32) -> i32 {
    return a.n * 10 + x
}

fn twoc(a: C, b: C) -> i32 {
    return a.n * 10 + b.n
}

fn onec(a: C, x: i32) -> i32 {
    return a.n * 10 + x
}

class Host {
    var k: i32 = 0
    fn Host(self) = default
    fn bothc(const self, a: C, b: C) -> i32 {
        return a.n * 10 + b.n
    }
}

/// `got` is `want`, every object ended once, no moved-from one was
/// destroyed, and at most `most` moves ran.
fn ck(got: i32, want: i32, most: i32, code: i32) -> i32 {
    var ok = got == want && made == ended && shells == 0 && moved <= most
    if !ok {
        println(
            f"case {code}: got {got}, made {made}, moved {moved}, ended {ended}, shells {shells}",
        )
    }

    made   = 0
    moved  = 0
    ended  = 0
    shells = 0
    return if (ok) => 0 else => 1
}

fn main() -> i32 {
    var r    = 0
    var x    = 0
    var host = Host()
    var five = 5

    // Followed by a plain value.
    x = one(m(1), five)
    r += ck(x, 15, 0, 4)

    x = m(1) + m(2)
    r += ck(x, 3, 0, 11)

    x = twoc(C(1), C(2))
    r += ck(x, 12, 0, 20)
    x = twoc(c(1), c(2))
    r += ck(x, 12, 0, 21)
    x = onec(c(1), seven())
    r += ck(x, 17, 0, 22)
    x = onec(c(1), five)
    r += ck(x, 15, 0, 23)
    x = host.bothc(c(1), c(2))
    r += ck(x, 12, 0, 24)
    x = twoc(b: c(2), a: c(1))
    r += ck(x, 12, 0, 25)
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
