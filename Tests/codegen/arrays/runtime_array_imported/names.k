// The length check of a call reads an extent another file writes: its names, its
// literals, a private constant, a constant of a third file, and a global that
// the arguments change. The caller declares fewer names than the callee's file,
// and its own literals differ.

import self::names_lib
import std::io

fn main() -> i32 {
    var m                        = 5u64
    var t: [i32; 4u8 as usize]
    var r: [i32; m as usize - 1]
    r[3] = 4
    io::println(f"name {names_lib::last_of(4, r, 7)}")
    io::println(f"literal {t.size()} {names_lib::pairs(2, r, 7)}")
    io::println(f"constants {names_lib::scaled(1, r, 7)}")
    io::println(f"global {names_lib::upto(r, names_lib::widen(4))}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      name 47
// CHECK-NEXT: literal 4 47
// CHECK-NEXT: constants 47
// CHECK-NEXT: global 44
