// A global, `static` or function-local `static` runtime array: built once
// by its initializer, the extent read then; inside the inline buffer when
// it fits 4 KiB, on the heap otherwise. A read before the initializer has
// run sees length 0, so its index check fails instead of reading anything.

import std::io

var cfg_calls: i64 = 0

@no_inline
fn config_len(n: usize) -> usize {
    cfg_calls += 1
    return n
}

class Cell {
    var v: i64 = 7
}

// runs before `small` is built: declaration order is initialization order
var early: usize = small.size()

static small: [i32; config_len(10)]
var big: [u64; config_len(5000)]
static cells: [Cell; config_len(3)]

fn counter(n: usize) -> usize {
    static hits: [usize; n]
    for i in 0..hits.size() {
        hits[i] += 1
    }

    return hits[0] * 100 + hits.size()
}

fn main() -> i32 {
    small[9] = 42
    big[4999] = 3
    var s: u64 = 0
    for x in big {
        s += x
    }

    var c: i64 = 0
    for x in cells {
        c += x.v
    }

    var first = counter(4)
    var second = counter(9)
    io::println(f"{early} {small.size()} {small[9]} {big.size()} {s} {c} {cfg_calls}")
    io::println(f"{first} {second}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 0 10 42 5000 3 21 3
// CHECK-NEXT: 104 204
