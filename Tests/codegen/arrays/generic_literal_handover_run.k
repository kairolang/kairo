// An array literal in a generic body takes each element over at its last
// use, like any other transfer: a by-value parameter or a local of the
// generic type moves into the array at an instance that cannot copy it, and
// is copied at one that can.

import std::io

class Token {
    var id: i32

    fn Token(self, id: i32) {
        self.id = id
    }

    @move fn Token(self, other: Self) {
        self.id = other.id
    }
}

fn <T> pair(v: T, w: T) -> usize {
    var a: [T; 2] = [v, w]
    return a.size()
}

fn <T> from_locals(v: T, w: T) -> usize {
    var x         = v
    var y         = w
    var a: [T; 2] = [y, x]
    return a.size()
}

fn main() -> i32 {
    io::println(f"pair {pair(Token(4), Token(5))}")
    io::println(f"locals {from_locals(Token(1), Token(2))}")
    io::println(f"copy {pair(7, 8)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      pair 2
// CHECK-NEXT: locals 2
// CHECK-NEXT: copy 2
