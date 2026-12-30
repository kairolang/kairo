// A temporary handed to a `fn` value or a closure lives as long as the call
// around it reads what the first one left, also where that call is the whole of
// a `return`, a declaration or a statement, in a generic body, and in the
// elements of a list a `for` walks.

import std::io::println

class D {
    var b: [i32; 4]
    var n: i32

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = 0
    }

    fn op finally(self) {
        self.b[0] = -100
        self.b[1] = -100
    }

    pub fn at(const self) -> *const i32 {
        return &self.b[0]
    }
}

var seen: i32 = 0

@no_inline fn n(x: i32) -> i32 {
    return x
}

fn read(p: *const i32, k: i32) -> i32 {
    seen = *p + k
    return seen
}

fn at(const d: D) -> *const i32 {
    return d.at()
}

fn at_two(const d: D, k: i32) -> *const i32 {
    return d.at()
}

class Service {
    pub var f: fn(D) -> *const i32

    fn Service(self) {
        self.f = at
    }

    pub fn go(self) -> i32 {
        return read(self.f(D(3)), n(1))
    }
}

/// Another body for a small `T`: its field is not the primary's.
struct <T> Tag { var k: i64 }

struct <P> Tag<P> requires sizeof P <= 4 { var p: *const P }

fn tagged(const d: D) -> Tag<i32> {
    return Tag<i32> { p: d.at() }
}

fn returned(f: fn(D) -> *const i32) -> i32 {
    return read(f(D(3)), n(1))
}

fn <T> generic(f: fn(D, T) -> *const i32, v: T) -> i32 {
    return read(f(D(3), v), n(1))
}

fn main() -> i32 {
    var f: fn(D) -> *const i32 = at
    println(f"return {returned(f)}")
    println(f"field {Service().go()}")
    println(f"generic {generic<i32>(at_two, 1)}")
    var x = read(f(D(3)), n(1))
    println(f"declaration {x}")
    seen = 0
    read(f(D(3)), n(1))
    println(f"statement {seen}")
    var t: fn(D) -> Tag<i32> = tagged
    var z = read(t(D(3)).p, n(1))
    println(f"specialized {z}")
    var c = fn (const d: D) -> *const i32 {
        return d.at()
    }

    var y = read(c(D(3)), n(1))
    println(f"closure {y}")
    var s = 0
    for v in [read(f(D(3)), n(1)), read(f(D(5)), 1)] {
        s += v
    }

    println(f"list {s}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      return 4
// CHECK-NEXT: field 4
// CHECK-NEXT: generic 4
// CHECK-NEXT: declaration 4
// CHECK-NEXT: statement 4
// CHECK-NEXT: specialized 4
// CHECK-NEXT: closure 4
// CHECK-NEXT: list 10
