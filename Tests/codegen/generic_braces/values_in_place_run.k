// A class value in braces is built in the field, with no move and no second
// destructor, where one declaration of the record has a constructor and the
// other has none. Its type may be generic itself.

import std::io::println

class M {
    pub var n: i32
    fn M(self, n: i32) {
        self.n = n
    }

    @move fn M(self, o: Self) {
        self.n = o.n
        println("move")
    }
}

class <T> Box {
    pub var n: i32
    fn Box(self, n: i32) {
        self.n = n
    }

    @move fn Box(self, o: Self) {
        self.n = o.n
        println("move box")
    }
}

struct <T> P { var g: M = M(1); var b: Box<T> = Box<T>(2); var c: i32 = 0 }
struct <T> P<*T> {
    var g: M       = M(1)
    var b: Box<*T> = Box<*T>(2)
    var c: i32     = 0
    fn P(self, k: i32) { }
}

fn <T> make(t: T) -> i32 {
    var p = P<T> { g: M(7), b: Box<T>(8), c: 9 }
    return p.g.n + p.b.n + p.c
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"{make(1)}")
    println(f"{make(&x)}")
    var p = P<i32> { g: M(3), b: Box<i32>(4) }
    println(f"{p.g.n + p.b.n}")
    return 0
}

// OUT-NOT: move
// OUT: 24
// OUT-NEXT: 24
// OUT-NEXT: 7

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
