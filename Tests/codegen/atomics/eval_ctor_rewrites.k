// An eval constructor that writes an atomic field at two places before the
// object exists: the object is built at compile time whichever writes run, and
// holds the value of the last one.

import std::io::println

class Paths {
    pub const id: i64
    pub var   n:  atomic i64 = 3

    eval fn Paths(self, a: bool, b: bool) {
        if a {
            self.n = 1
        }

        if b {
            self.n = 2
        }

        self.id = 9
    }
}

eval fn built(a: bool, b: bool) -> i64 {
    var p = Paths(a, b)
    return p.id * 10 + p.n
}

eval NONE   = built(false, false)
eval FIRST  = built(true, false)
eval SECOND = built(false, true)
eval BOTH   = built(true, true)

fn main() -> i32 {
    var both = Paths(true, true)
    println(f"{NONE} {FIRST} {SECOND} {BOTH} {both.n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 93 91 92 92 2
