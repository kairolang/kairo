// Each write of an atomic field before the object exists builds its value: a
// later one replaces an earlier one whichever paths ran, in a loop too. A
// derived class writes its base's field in place.

import std::io::println

class Paths {
    pub const id: i64
    pub var   n:  atomic i64 = 3

    fn Paths(self, a: bool, b: bool) {
        if a {
            self.n = 1
        }

        if b {
            self.n = 2
        }

        self.id = 9
    }
}

class Loop {
    pub const id: i64
    pub var   n:  atomic i64 = 3

    fn Loop(self, turns: i64) {
        for i in 0..turns {
            self.n = i + 10
        }

        self.id = 9
    }
}

class Updated {
    pub const id: i64
    pub var   n:  atomic i64

    fn Updated(self) {
        self.n = 1
        self.n += 4
        self.id = 9
    }
}

class Base {
    pub var n: atomic i64 = 3
}

class Derived derives Base {
    pub const id: i64

    fn Derived(self, a: bool, b: bool) {
        if a {
            self.n = 1
        }

        if b {
            self.n = 2
        }

        self.id = 9
    }
}

fn main() -> i32 {
    for a in [false, true] {
        for b in [false, true] {
            var p = Paths(a, b)
            var d = Derived(a, b)
            println(f"{p.id} {p.n} {d.id} {d.n}")
        }
    }

    var none = Loop(0)
    var some = Loop(3)
    var up   = Updated()
    println(f"{none.n} {some.n} {up.n}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      9 3 9 3
// CHECK-NEXT: 9 2 9 2
// CHECK-NEXT: 9 1 9 1
// CHECK-NEXT: 9 2 9 2
// CHECK-NEXT: 3 12 5
