// The backend gets a float literal as the value Sema rounded it to: a
// literal too small for its type is 0.0 at run time, reported by Kairo's own
// warning only, and an integer the type does not hold is its nearest value,
// silently. The backend has nothing left to warn about.

import std::io

eval E: f16 = 1e-10

fn d(x: f32 = 1e-50) -> f32 {
    return x
}

fn main() -> i32 {
    var bad = 0

    var a: f16    = 1e-10
    var b: f16    = -1e-10
    var c: bf16   = 1e-50
    var e: f32    = 1e-50
    var f: f64    = 1e-400
    var g         = 1e-400
    var h: f80    = 1e-5000
    var i: f128   = 1e-5000
    var l: f16    = 0x1p-30
    var m         = 1e-10f16
    if a != 0.0 || b != 0.0 || c != 0.0 || e != 0.0 || f != 0.0 || g != 0.0 {
        io::println("zero narrow")
        bad += 1
    }

    if h != 0.0 || i != 0.0 || l != 0.0 || m != 0.0 || E != 0.0 || d() != 0.0 {
        io::println("zero wide")
        bad += 1
    }

    var o: f16 = 65519
    var p: f32 = 16777217
    var r      = 16777217f32
    if o != 65504.0 || p != 16777216.0 || r != 16777216.0 {
        io::println("integer")
        bad += 1
    }

    io::println(f"bad {bad}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --implicit-check-not="warning [C"
// RUN: %t.exe | %FileCheck %s
// BUILD: warning [SC001W]: literal '1e-10' rounds to 0.0 at 'f16'
// CHECK: bad 0
