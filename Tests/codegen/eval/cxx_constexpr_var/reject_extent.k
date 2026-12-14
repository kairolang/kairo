// A C++ variable that is not `constexpr` is a run-time value: as an array
// length it makes a runtime array, whose length is read when the
// declaration runs.
ffi "c++" import "consts.h"
import std::io

fn main() -> i32 {
    var a: [u8; K_MUT]
    var b: [u8; K_CONST]
    io::println(f"{a.size()} {b.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 3 6
