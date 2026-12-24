// A file that only calls another file's functions with runtime-array
// parameters, and declares none of its own: their declarations and the length
// check of an `ffi "c"` call are complete here, an extent that reads a private
// constant of the other file included.

import std::io
import self::sums

fn main() -> i32 {
    var a = [1, 2, 3, 4]
    io::println(f"c {sums::last_of(2, a, 7)}")
    sums::first_to(4, &a, 9)
    io::println(f"c++ {a[0]}")
    io::println(f"kairo {sums::total(4, a)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      c 47
// CHECK-NEXT: c++ 9
// CHECK-NEXT: kairo 18
