// A vector of a move-only `T?`: built, read by a plain `for` binder, which
// borrows each element, moved, and every value freed once.

import std::io

var freed: i32 = 0

class Tr {
    pub var id: i32
    pub fn Tr(self, id: i32) { self.id = id }

    @move pub fn Tr(self, other: Self) {
        self.id  = other.id
        other.id = -1
    }

    pub fn op finally(self) {
        if self.id >= 0 {
            freed += 1
        }
    }
}

fn make(n: i32) -> Tr? {
    if n == 0 {
        return null
    }

    return Tr(n)
}

fn main() -> i32 {
    {
        var xs: [Tr?]
        xs.push(make(1))
        xs.push(make(0))
        xs.push(make(3))
        for x in xs {
            if x != null {
                io::println(f"x {x.id}")
            } else {
                io::println("null")
            }
        }

        var ys = xs
        io::println(f"moved {ys.size()} freed {freed}")
    }

    io::println(f"freed {freed}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      x 1
// CHECK-NEXT: null
// CHECK-NEXT: x 3
// CHECK-NEXT: moved 3 freed 0
// CHECK-NEXT: freed 2
