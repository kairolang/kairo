// A method that overrides a C++ base's virtual does so without a word, and a
// class derived from it may override it again. A call through the class runs
// the object's method with its effects, whatever the class's own one promises.

ffi "c++" import "inputs/plain_virtual.hh"

import std::io::println

var runs = 0

class Square derives Shape {
    pub fn Square(self) { }
    @pure
    pub fn area(const self) -> i32 {
        return 7
    }
}

class Counted derives Square {
    pub fn Counted(self) { }
    pub fn area(const self) -> i32 {
        runs += 1
        return 8
    }
}

@no_inline
fn through(const s: *Square) -> i32 {
    return s->area()
}

fn main() -> i32 {
    var c = Counted()
    through(&c)
    var last = through(&c)
    println(f"runs {runs} last {last}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK: runs 2 last 8
