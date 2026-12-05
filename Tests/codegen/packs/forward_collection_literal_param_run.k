// A list, set or map literal beside a forwarded pack, in a call the instance
// resolves, takes the type its parameter asks for when every candidate has
// one parameter at its place: `sum(args..., [1, 2])` at `v: [usize]` is a
// `[usize]`, as at a call resolved in place, though a list reaching a vector
// or a slice ranks Converted. After every expansion the argument counts from
// the back, before every expansion from the front.

import std::io

fn sum(a: i32, v: [usize]) -> usize {
    var s = a as usize
    for x in v {
        s += x
    }

    return s
}

fn first(v: [u8;], a: i32) -> u8 {
    return v[0] + (a as u8)
}

fn count(a: i32, s: {usize}) -> usize {
    return s.size() + (a as usize)
}

fn <...T> sum_fwd(...args: T) -> usize {
    return sum(args..., [1, 2])
}

fn <...T> first_fwd(...args: T) -> u8 {
    return first([7, 8], args...)
}

fn <...T> count_fwd(...args: T) -> usize {
    return count(args..., {3, 4, 5})
}

fn main() -> i32 {
    io::println(f"{sum_fwd(4)} {first_fwd(1)} {count_fwd(10)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 7 8 13
