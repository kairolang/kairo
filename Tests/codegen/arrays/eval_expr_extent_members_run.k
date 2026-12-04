// A fixed array whose length is an eval call with arguments (`[i32;
// grow(2)]`) or an expression over one (`[i32; grow(N) + 1]`,
// `[i32; sz<i64>() * 2]`) has its slice view's members and operators, as
// one whose length is a bare eval call does: `size()`, `is_empty()`,
// `last()`, a mutating member, and `==` comparing elements.

import std::io

eval fn grow(n: usize) -> usize {
    return n + 1
}

eval fn <T> sz() -> usize {
    return 2
}

eval N: usize = 2

fn main() -> i32 {
    var a: [i32; grow(2)]       = [1, 2, 3]
    var b: [i32; grow(N) + 1]   = [4, 5, 6, 7]
    var c: [i32; sz<i64>() * 2] = [8, 9, 10, 11]
    var d: [i32; grow(2)]       = [1, 2, 3]

    io::println(f"sizes {a.size()} {b.size()} {c.size()}")
    io::println(f"empty {a.is_empty()} {b.is_empty()} {c.is_empty()}")
    io::println(f"last {*unwrap!(b.last())} {*unwrap!(c.last())}")

    c.reverse()
    io::println(f"reversed {c[0]} {c[3]}")
    io::println(f"eq {a == d} in {5 in b}")

    return (a.size() + b.size() + c.size()) as i32
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo --type-check-only %s
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out; test $? -eq 11
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      sizes 3 4 4
// CHECK-NEXT: empty false false false
// CHECK-NEXT: last 7 11
// CHECK-NEXT: reversed 11 8
// CHECK-NEXT: eq true in true
