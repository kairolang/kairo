// A kept temporary has the size that its instance gives it, however large that is:
// a specialization of a small type can declare a member of a large one

import std::io::println

struct Large {
    var a: [i64; 40]
}

class <T> Box {
    pub var k: T

    pub fn Box(self, const k: T) {
        self.k = k
    }

    pub fn get(const self) -> T {
        return self.k
    }
}

class <> Box<u8> {
    pub var k: i64 = 700

    pub fn get(const self) -> Large {
        return Large { a: [self.k; 40] }
    }
}

fn <U> same(const x: U) -> U {
    return x
}

fn <U> size(const x: U) -> usize {
    return sizeof x
}

fn <T> body(const b: *Box<T>) {
    println(f"size {size(same(b->get()))}")
}

fn main() -> i32 {
    var a = Box<u16>(300)
    var b = Box<u8>()
    body(&a)
    body(&b)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until a generic body keeps a value of any size that an instance gives it
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      size 2
// CHECK-NEXT: size 320
