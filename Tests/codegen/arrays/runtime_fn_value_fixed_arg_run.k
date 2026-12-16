// A fixed array binds to a runtime-array parameter called through a `fn`
// value as it does in a direct call, for a `const` parameter and for an
// `@inout` one, which writes the array itself.

import std::io

fn total(n: usize, const a: [i64; n]) -> i64 {
    var s: i64 = 0
    for v in a {
        s += v
    }

    return s
}

fn fill(n: usize, @inout a: [i64; n]) {
    a[n - 1] = 40
}

fn main() -> i32 {
    var a:      [i64; 3] = [1, 2, 3]
    var by_name          = total
    var second = fn (m: usize, const b: [i64; m]) -> i64 {
        return b[1]
    }

    io::println(f"{total(3, a)} {by_name(3, a)} {second(3, a)}")
    var set = fill
    set(3, &a)
    io::println(f"{by_name(a.size(), a)}")
    var b: [i64; 2] = [1, 2]
    fill(2, &b)
    io::println(f"{b[1]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      6 6 2
// CHECK-NEXT: 43
// CHECK-NEXT: 40
