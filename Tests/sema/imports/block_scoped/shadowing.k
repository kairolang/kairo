// A name an import in a block brings shadows the file's declaration of that
// name inside the block, and only there.

import std::io

fn twice(x: i32) -> i32 {
    return x + 1000
}

fn inner() -> i32 {
    import self::lib::math::twice
    return twice(2)
}

fn outer() -> i32 {
    return twice(2)
}

fn main() -> i32 {
    io::println(f"{inner()} {outer()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 4 1002
