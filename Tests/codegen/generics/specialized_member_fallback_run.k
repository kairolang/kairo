// A `??` in a generic body works on the value that the instance has. A
// specialization gives the member a wider type than the first declaration does,
// and the nullable made of it has that type too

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

class <> Box<u8> {
    pub var k: i32 = 700

    pub fn get(const self) -> i32 {
        return self.k
    }
}

fn <U> same(const x: U) -> U {
    return x
}

fn <U> some(const x: U) -> U? {
    return x
}

fn <U> put(const x: U) {
    println(f"put {x}")
}

fn <T> all(const b: *Box<T>) {
    println(f"some {some(same(b->get())) ?? b->get()}")
    put(some(same(b->get())) ?? b->get())
}

fn main() -> i32 {
    var b = Box<u8>()
    all(&b)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until the nullable takes the instance's type
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      some 700
// CHECK-NEXT: put 700
