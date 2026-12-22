// A closure made in the constructor of a class with const fields runs a
// `for` over a generator that reads the constructor's own local, before the
// last const field is set and after it: the loop's body is the closure's,
// and runs once per element.

import std::io::println

fn upto(n: i32) -> yield i32 {
    for i in 0..n {
        yield i
    }
}

class Loops {
    pub const early: fn() -> i32
    pub const a:     i32
    pub var   late:  fn() -> i32

    fn Loops(self, n: i32) {
        var t = n * 10
        self.early = fn () -> i32 {
            var s = 0
            for x in upto(3) {
                s += x + t
            }

            return s
        }

        self.a = self.early()
        t += 1
        self.late = fn () -> i32 {
            var s = 0
            for x in upto(t) {
                if x == 1 {
                    continue
                }

                if x == 4 {
                    break
                }

                s += x
            }

            return s
        }
    }
}

fn main() -> i32 {
    var c = Loops(2)
    println(f"early {c.early()} {c.a}")
    println(f"late {c.late()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: early 63 63
// CHECK-NEXT: late 5
