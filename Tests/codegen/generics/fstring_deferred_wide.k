// A `<T: type>` body's f-string hole on an instance whose type some targets
// lack (f16, bf16, f80, f128, the wide ints) or that is a library record
// (byte) prints what the same value prints in a concrete hole: the instance
// puts it with FmtBuf's own put for that type, never the "no formatter for
// this instance's type" assert.

import std::io::println

fn <T: type> both(x: T) -> string { return f"{x}|{x}" }

fn main() -> i32 {
    var h: f16  = 1.5
    var g: bf16 = 2.5
    var e: f80  = 3.25
    var q: f128 = 4.125
    var a: i128 = -5
    var b: u128 = 7
    var c: i256 = -9
    var d: u512 = 11
    var y: byte = 0x41 as byte
    println(f"{h} {g} {e} {q} {a} {b} {c} {d} {y}")
    println(both(h))
    println(both(g))
    println(both(e))
    println(both(q))
    println(both(a))
    println(both(b))
    println(both(c))
    println(both(d))
    println(both(y))
    return 0
}

// --- lit wiring ---
// f80 is a type only where `long double` is x87.
// REQUIRES: clang, host-linux, host-x86_64
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 1.5 2.5 3.25 4.125 -5 7 -9 11 41
// CHECK-NEXT: 1.5|1.5
// CHECK-NEXT: 2.5|2.5
// CHECK-NEXT: 3.25|3.25
// CHECK-NEXT: 4.125|4.125
// CHECK-NEXT: -5|-5
// CHECK-NEXT: 7|7
// CHECK-NEXT: -9|-9
// CHECK-NEXT: 11|11
// CHECK-NEXT: 41|41
