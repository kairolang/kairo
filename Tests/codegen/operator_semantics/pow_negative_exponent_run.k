// `x ^^ n` with a negative `n` divides 1 by `x`, by the rules of `/`: 0
// crashes with the division-by-zero message, and nothing after it runs. Any
// other integer base gives 0, 1 or -1, and a float base its reciprocal.

import std::io::println

@no_inline
fn power(x: i32, n: i32) -> i32 {
    return x ^^ n
}

fn main(argc: i32) -> i32 {
    println(
        f"{power(2, -argc)} {power(1, -3 * argc)} {power(-1, -3 * argc)} {power(-1, -2 * argc)}",
    )

    println(f"{power(i32::MIN, -argc)} {(4.0 * argc as f64) ^^ -argc}")
    var small: i8 = -1
    println(f"{small ^^ -argc}")
    power(argc - 1, -argc)
    println("not reached")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not=reached
// RUN: %FileCheck %s --input-file=%t.err --check-prefix=ERR
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2.out 2> %t.o2.err; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2.out --implicit-check-not=reached
// RUN: %FileCheck %s --input-file=%t.o2.err --check-prefix=ERR
// CHECK:      0 1 -1 1
// CHECK-NEXT: 0 0.25
// CHECK-NEXT: -1
// ERR: kairo: division by zero
