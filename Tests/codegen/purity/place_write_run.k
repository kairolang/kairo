// A write to a place that is not a name is a write to memory: an element whose
// index has an effect of its own, and the place a user `op []` gives. The
// caller sees each one.

import std::io::println

struct Cells {
    var p: *i32
    fn op [] (const self, i: i32) -> *i32 {
        return self.p
    }
}

@no_inline
fn put(buf: *i32, n: i32, v: i32) -> i32 {
    var i = n
    buf[i++] = v
    return i
}

@no_inline
fn put_or(buf: *i32, n: i32) -> i32 {
    var i = n
    buf[i++] |= 128 + i
    return 1
}

@no_inline
fn assigns(c: Cells) -> i32 {
    c[0] = 5
    return 1
}

@no_inline
fn adds(c: Cells) -> i32 {
    c[0] += 4
    return 1
}

@no_inline
fn steps(c: Cells) -> i32 {
    c[0]++
    return 1
}

fn main() -> i32 {
    var xs: [i32; 4] = [0, 0, 0, 0]
    var n            = put(&xs[0], 0, 11)
    n = put(&xs[0], n, 22)
    println(f"{n} {xs[0]} {xs[1]}")
    put_or(&xs[0], 2)
    println(f"{xs[2]}")
    var v = 0
    assigns(Cells { p: &v })
    println(f"{v}")
    adds(Cells { p: &v })
    println(f"{v}")
    steps(Cells { p: &v })
    println(f"{v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      2 11 22
// CHECK-NEXT: 131
// CHECK-NEXT: 5
// CHECK-NEXT: 9
// CHECK-NEXT: 10
