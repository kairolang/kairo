// A generic free function in one module (algo::sort3), the conformance it needs
// in a second (order's extension of KeyLess), the use in a third: the
// witness is written here, through order::sort_key and by naming both directly.

import algo::sort3
import order::{
    KeyLess,
    sort_key,
}
import std::io

fn neg(a: *const i64) -> i64 {
    return -*a
}

fn same(a: *const i32) -> i32 {
    return *a
}

fn main() {
    var w: [i64]  = [1, 3, 2]
    var t: [i64;] = w
    sort_key(t, neg)
    io::println(f"through {w[0]} {w[1]} {w[2]}")

    var x: [i32]  = [9, 7, 8]
    var u: [i32;] = x
    sort3<i32, KeyLess<i32, i32>>(u, KeyLess<i32, i32>(same))
    io::println(f"direct {x[0]} {x[1]} {x[2]}")
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe -fsema-agreement --interface-pch=off --cache-dir %t.d/off
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe -fsema-agreement --interface-pch=on --cache-dir %t.d/on
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: through 3 2 1
// CHECK: direct 7 8 9
