// The value of a field in a record literal points into a temporary whose type
// is a parameter of the function. The temporary lives to the end of the
// statement, as one of a class type does. A field that cannot move is still
// built in its place beside such a value.

import std::io::println

class D {
    var n: i32
    var b: [i32; 4]

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n}")
        }

        self.b[0] = -100
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

var trace: string = ""

fn say(const s: string) {
    trace.push_string(s)
    trace.push_string(" ")
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {trace}")
    trace.clear()
}

class Pin {
    var n: i32

    fn Pin(self) {
        self.n = 0
    }

    fn Pin(self, n: i32) {
        self.n = n
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

interface View {
    fn all(const self) -> [const i32;]
}

extend D impl View { }

struct Keep {
    var v: [const i32;]
    var k: i32
    var p: *i32
}

struct Pinned {
    var m: Pin
    var k: i32
    var p: *i32
}

fn <T impl View> view(const t: T) -> [const i32;] {
    return t.all()
}

fn <T impl View> count(const t: T) -> i32 {
    return t.all()[0]
}

fn first(const s: Keep) -> i32 {
    say(f"k{s.k}")
    return s.v[0]
}

fn sum(const s: Pinned) -> i32 {
    return s.m.n + s.k
}

fn <T impl View> generic(q: fn() -> T, x: *i32) -> i32 {
    return first(Keep { v: view<T>(q()), k: 2, p: x })
}

fn concrete(x: *i32) -> i32 {
    return first(Keep { v: view(D(4)), k: 2, p: x })
}

fn <T impl View> pinned(q: fn() -> T, x: *i32) -> i32 {
    return sum(Pinned { m: Pin(10), k: count<T>(q()), p: x })
}

fn main() -> i32 {
    var i = 0
    end("generic", generic(fn () -> D { return D(3) }, &i))
    end("concrete", concrete(&i))
    println(f"pinned: {pinned(fn () -> D { return D(5) }, &i)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: generic: 3 k2 ~3
// CHECK-NEXT: concrete: 4 k2 ~4
// CHECK-NEXT: pinned: 15
