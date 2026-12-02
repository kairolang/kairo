// A generic function or method calling itself with an argument of its own
// parameter type deduces that parameter, as any call from a generic body
// does, and the instance runs. Covers by-value, pointer and returned T, a
// move-only T, mutual recursion and a generic method.

import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) {
        self.v = v
    }

    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) {
        println(f"dtor {self.v}")
    }
}

fn <T> rec(x: T, n: i32) {
    if n > 0 {
        rec(x, n - 1)
    }
}

fn <T> rec_ret(x: T, n: i32) -> T {
    if n > 0 {
        return rec_ret(x, n - 1)
    }

    return x
}

fn <T> rec_ptr(p: *T, n: i32) -> i32 {
    if n > 0 {
        return rec_ptr(p, n - 1) + 1
    }

    return 0
}

fn <T> pong(x: T, n: i32) -> i32

fn <T> ping(x: T, n: i32) -> i32 {
    if n > 0 {
        return pong(x, n - 1)
    }

    return 0
}

fn <T> pong(x: T, n: i32) -> i32 {
    if n > 0 {
        return ping(x, n - 1)
    }

    return 1
}

class S {
    pub fn <T> m(self, x: T, n: i32) -> i32 {
        if n > 0 {
            return self.m(x, n - 1) + 1
        }

        return 0
    }
}

fn main() -> i32 {
    rec(M(2), 2)
    rec(5, 3)
    var r = rec_ret(7, 3) - 7
    var k = 4
    r += rec_ptr(&k, 3) - 3
    r += ping(2, 3) - 1
    var s = S()
    r += s.m(1.5, 2) - 2
    println(f"r {r}")
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: dtor 2
// OUT: r 0
