// A generic body's f-string hole on f16, bf16 or f128 prints what the same
// value prints in a concrete hole: the instance takes FmtBuf's put for the
// type, never the "no formatter for this instance's type" assert. Each line
// prints the concrete hole, then the generic one.

import std::io::println

fn <T> one(x: T) -> string { return f"{x}" }

fn main() -> i32 {
    var h: f16  = 1.5
    var g: bf16 = 2.5
    var q: f128 = 4.125
    println(f"f16 {h}|{one(h)}")
    println(f"bf16 {g}|{one(g)}")
    println(f"f128 {q}|{one(q)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// f16, bf16 and f128 are types on every Linux target this suite runs on.
// REQUIRES: clang, host-linux
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      f16 1.5|1.5
// CHECK-NEXT: bf16 2.5|2.5
// CHECK-NEXT: f128 4.125|4.125
