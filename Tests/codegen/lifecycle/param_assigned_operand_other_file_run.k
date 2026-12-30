// A function of another file takes a value that was bound to a local ahead of
// the call. The value the function replaces ends once. The new value is
// number 0, which nothing reads.

import self::inputs::param_assigned_operand_lib::*
import std::io::println

@no_inline fn yes() -> bool {
    return true
}

fn main() -> i32 {
    sets(Tag(1), yes())
    println(f"sets: {ends[1]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: sets: 1
