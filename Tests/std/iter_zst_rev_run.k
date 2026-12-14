// A slice iterator over zero-sized elements walked from the back: every
// element is visited once, though they all share one address, and a walk
// stopped early leaves the elements it did not reach.

import std::iter::*

struct Marker { }

var seen: usize = 0

fn one(acc: usize, p: *const Marker) -> usize = acc + 1

fn third(p: *const *const Marker) -> bool {
    seen += 1
    return seen == 3
}

fn main() -> i32 {
    var v: [Marker] = [Marker { }, Marker { }, Marker { }, Marker { }, Marker { }]
    if iter(v.iter()).rev().fold<usize>(0, one) != 5 {
        return 1
    }

    var it = iter(v.iter()).rev()
    if !it.any(third) || seen != 3 {
        return 2
    }

    if it.count() != 2 {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
