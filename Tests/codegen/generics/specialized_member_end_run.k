// A temporary made in a hole of an f-string ends with the statement, and so does
// one whose class only a specialization gives the member: the line is printed
// before the object says that it ends

import std::io::println

class <T> Box {
    pub var k: T

    pub fn Box(self, const k: T) {
        self.k = k
    }

    pub fn get(const self) -> T {
        return self.k
    }
}

/// Says when it ends
class Loud {
    pub var n: i32

    pub fn Loud(self, n: i32) {
        self.n = n
    }

    pub fn op finally(self) {
        println(f"end {self.n}")
    }
}

class <> Box<i16> {
    pub var k: i32 = 9

    pub fn get(const self) -> Loud {
        return Loud(self.k)
    }
}

fn <U> size(const x: U) -> usize {
    return sizeof x
}

fn <T> sized(const b: *Box<T>) {
    println(f"size {size(b->get())}")
}

fn main() -> i32 {
    var b = Box<i16>()
    sized(&b)
    println("done")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 4
// CHECK-NEXT: end 9
// CHECK-NEXT: done
