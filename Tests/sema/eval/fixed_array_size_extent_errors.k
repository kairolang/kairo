// Where `a.size()` is no constant, an array length that names it makes a
// runtime array: a receiver whose type T cannot read (an inferred local),
// and a `size` the type declares itself, which the length then calls.

import std::io

extend [i32; 3] {
    fn size(const self) -> usize {
        return 30
    }
}

fn main() -> i32 {
    var a = [1, 2, 3, 4]
    var b: [u8; a.size()]
    var c: [i32; 3] = [1, 2, 3]
    var d: [u8; c.size()]
    io::println(f"{b.size()} {d.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 4 30
