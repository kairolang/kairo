// A value that can be neither copied nor moved, computed from a temporary, is
// built in its field by braces in a generic body at an instance whose class is an
// aggregate, also where a specialization of the record has a constructor.

import std::io::println

class Pin {
    pub var n: usize
    fn Pin(self, n: usize) {
        self.n = n
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

fn text(n: i32) -> string {
    return f"text {n}"
}

struct <T> P { var g: Pin = Pin(1); var b: i32 = 0 }
struct <T> P<*T> {
    var g: Pin = Pin(1)
    var b: i32 = 0
    fn P(self, k: i32) { }
}

fn <T> make(t: T) -> usize {
    var p = P<T> { g: Pin(text(7).size()), b: 2 }
    return p.g.n
}

fn main() -> i32 {
    println(f"{make(1)}")
    return 0
}

// OUT: 6

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
