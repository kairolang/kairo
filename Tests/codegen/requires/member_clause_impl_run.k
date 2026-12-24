// `requires T impl I` and `requires !(T impl I)` never tie, on members as on
// free functions: the instance keeps exactly one of the two.

import std::io::println

interface Named {
    fn name(const self) -> i32
}

class Yes impl Named {
    pub fn name(const self) -> i32 = 1
}

class No { }

class <T> Box {
    var n: i32 = 0

    fn Box(self) { }
    fn Box(self, v: T, a: i32) requires T impl Named {
        self.n = 1
    }

    fn Box(self, v: T, a: i64) requires !(T impl Named) {
        self.n = 2
    }

    fn kind(self, a: i32) -> i32 requires T impl Named {
        return 1
    }

    fn kind(self, a: i64) -> i32 requires !(T impl Named) {
        return 2
    }
}

fn main() -> i32 {
    var y = Box<Yes>()
    var n = Box<No>()
    println(f"{y.kind(0)} {n.kind(0)}")
    var a = Box<Yes>(Yes(), 0)
    var b = Box(Yes(), 0)
    var c = Box<No>(No(), 0)
    var d = Box(No(), 0)
    println(f"{a.n} {b.n} {c.n} {d.n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: 1 2
// CHECK-NEXT: 1 1 2 2
