// An element handed off with `std::move(x[i])` is moved out through the
// place form of the subscript: the callee gets the element's value, and the
// container, assigned again, is usable.

import std
import std::io

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) {
        self.id = id
    }

    @move fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

fn take(@move t: Tok) -> i32 {
    return t.id
}

fn main() -> i32 {
    var v:    [Tok] = [Tok(7), Tok(8)]
    var first       = std::move(v[1])
    v = [Tok(9)]
    var r = take(std::move(v[0]))
    v = [Tok(11), Tok(12)]
    io::println(f"{first.id} {r} {v[1].id}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 8 9 12
