// A `try` in a generic body works on the value that the instance has. A
// specialization gives the member a wider type than the first declaration does,
// and the checked result made of it has that type too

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

struct Bad {
    var n: i32
}

fn <U> same(const x: U) -> U {
    return x
}

fn <U> check(x: U) panic(Bad) -> U {
    if sizeof x > 100 {
        panic Bad { n: 1 }
    }

    return x
}

fn <U> put(const x: U) {
    println(f"put {x}")
}

fn <T> all(const b: *Box<T>) {
    println(f"try {try check(same(b->get())) catch => b->get()}")
    put(try check(same(b->get())) catch => b->get())
}

fn main() -> i32 {
    var b = Box<u8>()
    all(&b)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until the checked result takes the instance's type
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      try 700
// CHECK-NEXT: put 700
