// cxx::std::move of a COPY element of a const container copies it: the
// container keeps its value. A mutable container hands its move-only
// element off.

ffi "c++" import "utility"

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

fn first_twice(const v: [i32]) -> i32 {
    var a = cxx::std::move(v[0])
    return a + v[0]
}

fn main() -> i32 {
    var n: [i32] = [20, 1]
    var t: [Tok] = [Tok(2)]
    var k        = cxx::std::move(t[0])
    io::println(f"{first_twice(n)} {n[0]} {k.id}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: 40 20 2
