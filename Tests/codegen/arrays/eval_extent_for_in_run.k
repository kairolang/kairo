// `for x in a` over a fixed array whose length is an eval call or an eval
// expression over no generic parameter (`[i32; grow(2)]`,
// `[i32; sz<i64>() * 2]`) visits every element: the length is the same for
// every use, so the loop counts by the array's slice view. An array held in
// a local and one in a field are each walked once, in order.

import std::io

eval fn grow(n: usize) -> usize {
    return n * 2
}

eval fn <T> sz() -> usize {
    return 3
}

class Holder {
    pub var items: [i32; grow(1)] = [100, 200]
}

fn main() -> i32 {
    var a: [i32; grow(2)]       = [1, 2, 3, 4]
    var b: [i32; sz<i64>() * 2] = [10, 11, 12, 13, 14, 15]
    var h                       = Holder()

    var sa: i32 = 0
    for x in a {
        sa += x
    }

    var sb:   i32 = 0
    var order     = ""
    for x in b {
        sb += x
        order += f" {x}"
    }

    var sh: i32 = 0
    for x in h.items {
        sh += x
    }

    io::println(f"a {sa} b {sb} h {sh}")
    io::println(f"order{order}")
    return sa
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out; test $? -eq 10
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      a 10 b 75 h 300
// CHECK-NEXT: order 10 11 12 13 14 15
