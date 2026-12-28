// A specialization or an extension written in a branch of an `eval if` gives a
// function its body like any other: a call that reaches it has its effects,
// also in a file that does not import the one with the branch.

import self::inputs::far_branch::calls
import self::inputs::far_branch::generic::*
import self::inputs::far_branch::replacements
import std::io::println

fn main() -> i32 {
    var b = Box<u8>()
    calls::at_file(1)
    calls::at_file(1)
    println(f"at_file {count()}")
    calls::in_else(1)
    calls::in_else(1)
    println(f"in_else {count()}")
    calls::extended(&b)
    calls::extended(&b)
    println(f"extended {count()}")
    calls::in_extension(&b)
    calls::in_extension(&b)
    println(f"in_extension {count()}")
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
// CHECK:      at_file 2
// CHECK-NEXT: in_else 4
// CHECK-NEXT: extended 6
// CHECK-NEXT: in_extension 8
