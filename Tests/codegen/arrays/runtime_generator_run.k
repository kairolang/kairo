// A runtime array in a generator body takes the heap: the frame is
// suspended at each yield, so its storage cannot be on the stack. Elements
// are built and destroyed once, across the suspensions.

import std::io

var gone: i64 = 0

class Cell {
    var v: i64 = 2
    fn op finally(self) {
        gone += 1
    }
}

fn halves(n: usize) -> yield i64 {
    var a: [Cell; n]
    var b = [5i64; n]
    for i in 0..a.size() {
        yield a[i].v * b[i]
    }
}

fn main() -> i32 {
    var s: i64 = 0
    for x in halves(4) {
        s += x
    }

    for x in halves(0) {
        s += x
    }

    io::println(f"{s} {gone}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 40 4
