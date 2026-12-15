// A `const` runtime-array parameter is a read-only view in a `fn` type as it
// is in a declaration: a closure that captures nothing and a function's name
// both become the `fn` value, called with a writable array and with
// another function's `const` parameter. An `@inout` one stays writable.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn total(n: usize, const a: [i64; n]) -> i64 {
    var s: i64 = 0
    for v in a {
        s += v
    }

    return s
}

fn forward(n: usize, const a: [i64; n]) -> i64 {
    var last = fn (m: usize, const b: [i64; m]) -> i64 {
        return b[m - 1]
    }

    var by_name = total
    return last(n, a) + by_name(n, a)
}

fn main() -> i32 {
    var n = len_of(3)
    var a = [5i64; n]
    a[1] = 7
    var second = fn (m: usize, const b: [i64; m]) -> i64 {
        return b[1]
    }

    var by_name = total
    var set = fn (m: usize, @inout b: [i64; m]) {
        b[m - 1] = 9
    }

    set(n, &a)
    io::println(f"{second(n, a)} {by_name(n, a)} {forward(n, a)}")

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 7 21 30
