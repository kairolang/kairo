// A closure made in the constructor of a class with const fields holds the
// constructor's own locals as any closure does, whether it is made before
// the last const field is set or after, by copy, by pointer or nested, and
// its body is a function of its own.

import std::io::println

class Before {
    pub const f: fn(i32) -> i32
    pub const a: i32
    pub var k: i32 = 0

    fn Before(self, n: i32) {
        var t = n + 1
        self.f = fn (x: i32) -> i32 {
            if x > 100 {
                return 0
            }

            var sum = t
            sum += x
            return sum
        }
        self.a = t
        self.k = t + self.f(1)
    }
}

class After {
    pub const a: i32
    pub var f: fn(i32) -> i32

    fn After(self, n: i32) {
        var t = n * 2
        self.a = t
        t += 1
        self.f = fn (x: i32) -> i32 {
            var inner = fn (y: i32) -> i32 { return t * y }
            return inner(x) + t
        }
    }
}

class Through {
    pub const a: i32
    pub var seen: i32 = 0

    fn Through(self, n: i32) {
        var t = n
        var bump = fn ()|*t| { *t += 5 }
        bump()
        self.a = t
        t += 5
        self.seen = t
    }
}

fn main() -> i32 {
    var b = Before(3)
    println(f"before {b.f(4)} {b.a} {b.k}")
    var a = After(3)
    println(f"after {a.f(4)} {a.a}")
    var t = Through(1)
    println(f"through {t.a} {t.seen}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: before 8 4 9
// CHECK-NEXT: after 35 6
// CHECK-NEXT: through 6 11
