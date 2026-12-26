// A constructor that builds an atomic field before the object exists, since a
// const field comes after it: on every path, on some paths, twice on one of
// them, and with an update once the object is built. The same class with no const field writes the
// field in place.

import std::io::println

class Late {
    pub const id: i64
    pub var   n:  atomic i64 = 3
    pub var   m:  atomic i32

    fn Late(self, x: i64) {
        self.m = 4
        if x > 10 {
            self.n = x
        }

        if x > 15 {
            self.n = x + 100
        }

        self.id = x
        self.n += 1
        self.m += 1
    }
}

class Plain {
    pub var n: atomic i64

    fn Plain(self, x: i64) {
        self.n = x
        self.n += 1
    }
}

fn main() -> i32 {
    var a = Late(20)
    var b = Late(1)
    var d = Late(12)
    var c = Plain(7)
    println(f"{a.id} {a.n} {a.m}")
    println(f"{b.id} {b.n} {b.m}")
    println(f"{d.id} {d.n} {d.m}")
    println(f"{c.n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      20 121 5
// OUT-NEXT: 1 4 5
// OUT-NEXT: 12 13 5
// OUT-NEXT: 8
// RUN: %kairo %s --print-ir-no-deps --cache-dir %t.d | %FileCheck %s --check-prefix=CXX \
// RUN:   -DI64=%if host-darwin || host-windows %{"signed long long"%} %else %{"signed long"%}
// CXX: __kairo_slot<{{ ?}}::__kairo_atomic<[[I64]]>{{ ?}}> n;
