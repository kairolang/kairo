// Statics of `extend` blocks for three instances of one generic record, two
// in the record's file and one in a third file, called from a fourth: each
// call runs the static of the instance it names.

import std::io::println
import self::boxes::Box
import self::wide

fn main() -> i32 {
    var a = Box<i64>::make(3)
    var b = Box<i32>::make(3)
    var c = Box<i16>::make(3)
    println(f"{a} {b} {c}")
    // CHECK: 204 107 403
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
