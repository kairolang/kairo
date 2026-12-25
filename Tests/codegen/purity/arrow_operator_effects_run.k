// `->` on a value of a class with its own `op ->` is a call of it, so each
// one has its effects.

import std::io::println

var ticks = 0

struct Point { var x: i32 }

struct Handle {
    var at: *Point
    fn op -> (const self) -> *Point {
        ticks += 1
        return self.at
    }
}

@no_inline
fn first(h: *const Handle) -> i32 {
    return (*h)->x
}

fn main() -> i32 {
    var p = Point { x: 3 }
    var h = Handle { at: &p }
    first(const &h)
    var a = first(const &h) + first(const &h)
    println(f"{ticks} {a}")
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
// CHECK:      3 6
