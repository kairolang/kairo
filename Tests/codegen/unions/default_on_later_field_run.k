// A union whose default is on a field other than the first: a new value
// holds that field and its default, and no other field is initialized.

import std::io::println

union One {
    var i: i32
    var f: f32 = 2.0
}

fn main() -> i32 {
    var o = One()
    println(f"f {o.f}")

    o.i = 5
    println(f"i {o.i}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: f 2
// CHECK-NEXT: i 5
