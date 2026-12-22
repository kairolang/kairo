// '0' pads a number with zeros after its sign. inf and nan have no digits to pad, so they take spaces, right-aligned
// as a number is.

import std::io::println

fn main() -> i32 {
    var zero:  f64 = 0.0
    var inf        = 1.0 / zero
    var nan        = zero / zero
    var fzero: f32 = 0.0
    var finf:  f32 = 1.0f32 / fzero

    // CHECK: inf [     inf] [    -inf] [    +inf] [     inf]
    println(f"inf [{inf:08}] [{-inf:08}] [{inf:+08}] [{finf:08}]")
    // CHECK-NEXT: nan [     nan] [    +nan] [     NAN] [     INF]
    println(f"nan [{nan:08}] [{nan:+08}] [{nan:08E}] [{inf:08E}]")
    // CHECK-NEXT: narrow [inf] [inf] [-inf]
    println(f"narrow [{inf:03}] [{inf:02}] [{-inf:0}]")
    // CHECK-NEXT: finite [-00003.5] [+00002.5] [-0000000]
    println(f"finite [{-3.5:08}] [{2.5:+08}] [{-zero:08}]")

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --strict-whitespace
