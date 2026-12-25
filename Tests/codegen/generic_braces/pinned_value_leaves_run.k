// A field built in place, a value moved from a local and a value that leaves the
// function, in braces of a generic body. The instance the first declaration
// serves is an aggregate and builds them, although a specialization with a
// constructor could not: each destructor runs once, staying and leaving.

import std::io::println

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
        self.n = -1
    }

    @move fn Buf(self, other: Self) = default
}

class Pin {
    pub var n: i32
    fn Pin(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"unpin {self.n}")
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct <T> Gen { var p: Pin = Pin(0); var m: Buf = Buf(0); var k: i32 = 0 }
struct <T> Gen<*T> {
    var p: Pin = Pin(0)
    var m: Buf = Buf(0)
    var k: i32 = 0
    fn Gen(self, n: i32) { }
}

fn <T> build(t: T, q: i32) -> i32 {
    var b = Buf(q)
    var x = Gen<T> { p: Pin(1), m: b, k: ({ if q > 7 { return 0 } q }) }
    println(f"own {x.m.n} {x.k}")
    return 1
}

fn main() -> i32 {
    println(f"{build(1, 5)}")
    println(f"{build(1, 9)}")
    return 0
}

// OUT:      own 5 5
// OUT-NEXT: drop 5
// OUT-NEXT: unpin 1
// OUT-NEXT: 1
// OUT-NEXT: drop 9
// OUT-NEXT: unpin 1
// OUT-NEXT: 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
