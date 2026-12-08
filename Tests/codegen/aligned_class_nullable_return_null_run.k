// `return null` from a static fn returning `T?` where T is an over-aligned
// (64-byte) class with a non-trivial layout, both in the class body and in
// an extend block, at -O0 and -O2.

// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines

import std::io::*

@align(64)
class Wide {
    var bits: u64
    var pad:  [u64; 7]

    static fn make(x: i32) -> Wide? {
        if x < 0 {
            return null
        }

        var w = Wide()
        w.bits = x as u64
        return w
    }
}

extend Wide {
    static fn make2(x: i32) -> Wide? {
        if x < 0 {
            return null
        }

        var w = Wide()
        w.bits = x as u64
        return w
    }
}

fn main() -> i32 {
    var a = Wide::make(-1)
    var b = Wide::make(5)
    var c = Wide::make2(-1)
    var d = Wide::make2(7)
    println(f"{a == null} {b != null} {c == null} {d != null}")
    return 0
}

// CHECK: true true true true
