// An eval function takes and returns a nullable: a present argument, a
// `null` one, a nullable result, and `??` over it all fold at compile
// time.

import std::io

eval fn ev(x: i32?) -> i32 {
    if !x? {
        return 0
    }

    return x + 1
}

eval fn half(x: i32) -> i32? {
    if x % 2 != 0 {
        return null
    }

    return x / 2
}

eval fn or_else(x: i32?, d: i32) -> i32 {
    return x ?? d
}

const E = ev(4)
const F = ev(null)
const H = or_else(half(8), -1)
const J = or_else(half(7), -1)

fn main() {
    io::println(f"{E} {F} {H} {J}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK: 5 0 4 -1
