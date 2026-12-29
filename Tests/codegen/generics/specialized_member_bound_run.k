// An argument with a call behind it is bound to a local of the statement first,
// so that the two run in the order written. The local has the type the instance
// gives the argument, which a specialization can declare wider than the first
// declaration does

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

fn seven() -> i32 {
    println("seven")
    return 7
}

fn <U> show(const x: U, y: i32) -> string {
    return f"{x} {y}"
}

fn <U> first(const x: U, y: i32) -> U {
    return x
}

fn <T> all(const b: *Box<T>) {
    println(f"two {show(b->get(), seven())}")
    println(f"deep {show(first(b->get(), seven()), seven())}")
}

fn main() -> i32 {
    var wide   = Box<u16>(300)
    var narrow = Box<u8>()
    all(&wide)
    all(&narrow)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL until the local of a bound argument takes the instance's type
// XFAIL: *
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      seven
// CHECK-NEXT: two 300 7
// CHECK-NEXT: seven
// CHECK-NEXT: seven
// CHECK-NEXT: deep 300 7
// CHECK-NEXT: seven
// CHECK-NEXT: two 700 7
// CHECK-NEXT: seven
// CHECK-NEXT: seven
// CHECK-NEXT: deep 700 7
