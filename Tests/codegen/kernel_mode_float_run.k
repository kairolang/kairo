// --kernel-mode on x86-64 is soft float, and a program that computes with f32
// and f64 runs: arithmetic, comparison, conversions both ways, a function
// returning a float, a struct with float parts returned by value, sqrt, fma
// and formatting. The runtime brings its own soft-float helpers: a sysroot's
// take their operands in SSE registers, and 3.75 < 4.0 read false through
// them.

import std::io

pub struct Pair {
    pub var a: f64
    pub var b: f32
}

pub fn half(x: f64) -> f64 {
    return x / 2.0
}

pub fn pair(a: f64) -> Pair {
    return Pair { a: a * 3.0, b: (a as f32) - 0.5 }
}

pub fn less(a: f64, b: f64) -> bool {
    return a < b
}

fn main() -> i32 {
    var x: f64 = 7.5
    var y: f32 = 1.25
    var p      = pair(2.0)
    io::println(f"half {half(x)}")
    io::println(f"less {less(3.75, 4.0)} {less(4.0, 3.75)} {3.75 < x}")
    io::println(f"sum {x + 0.25} {y * 4.0} {x - 10.0} {x / 3.0}")
    io::println(f"pair {p.a} {p.b}")
    var n: i32 = -17
    var m: i64 = 9007199254740993
    var u: u64 = 18446744073709551615
    io::println(f"to {n as f64} {m as f64} {u as f64} {n as f32}")
    io::println(
        f"from {(x * -3.0) as i32} {(1e15 as f64) as i64} {(3e9 as f64) as u32} {(y * 8.0) as u8}",
    )

    io::println(f"wide {y as f64} {(x / 3.0) as f32}")
    io::println(f"sqrt {(2.0 as f64).sqrt()} {(2.0 as f32).sqrt()}")
    io::println(f"fma {(0.1 as f64).fma(10.0, -1.0)}")
    io::println(f"fmt {x:.3} {y:e} {-0.0 as f64} {1.0e300 * 1.0e10}")
    return 0
}

// CHECK: half 3.75
// CHECK-NEXT: less true false true
// CHECK-NEXT: sum 7.75 5 -2.5 2.5
// CHECK-NEXT: pair 6 1.5
// CHECK-NEXT: to -17 9007199254740992 1.8446744073709552e+19 -17
// CHECK-NEXT: from -22 1000000000000000 3000000000 10
// CHECK-NEXT: wide 1.25 2.5
// CHECK-NEXT: sqrt 1.4142135623730951 1.4142135
// CHECK-NEXT: fma 5.551115123125783e-17
// CHECK-NEXT: fmt 7.5 1.25e+00 -0 inf

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --target=x86_64-linux-musl --kernel-mode -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
