// A fixed array whose length is an eval call (`[i32; sz()]`,
// `[i32; sz<i64>()]`, `[i32; Dims::rows()]`) has its slice view's members
// and operators, as `[i32; 3]` does: the length is the same for every use,
// so the view carries it at run time. `size()` and `is_empty()` read it, a
// mutating member runs on the array's own storage, and `==`, `!=` and `in`
// compare elements.

import std::io

eval fn plain() -> usize {
    return 3
}

eval fn <T> sized() -> usize {
    return 4
}

class Dims {
    eval fn rows() -> usize {
        return 2
    }
}

fn main() -> i32 {
    var a: [i32; plain()]      = [1, 2, 3]
    var b: [i32; sized<i64>()] = [5, 6, 7, 8]
    var c: [i32; Dims::rows()] = [9, 10]
    var d: [i32; plain()]      = [1, 2, 3]

    io::println(f"sizes {a.size()} {b.size()} {c.size()}")
    io::println(f"empty {a.is_empty()} {b.is_empty()} {c.is_empty()}")
    io::println(f"first {a.first() != &null}")

    b.reverse()
    io::println(f"reversed {b[0]} {b[3]}")

    io::println(f"eq {a == d} ne {a != d} in {2 in a} {4 in a}")
    d[0] = 7
    io::println(f"after write eq {a == d}")

    return (a.size() + b.size() + c.size()) as i32
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out; test $? -eq 9
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      sizes 3 4 2
// CHECK-NEXT: empty false false false
// CHECK-NEXT: first true
// CHECK-NEXT: reversed 8 5
// CHECK-NEXT: eq true ne false in true false
// CHECK-NEXT: after write eq false
