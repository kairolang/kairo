// An f80 literal too small for the type is 0.0 at run time, reported by
// Kairo's own warning only: the backend has nothing left to warn about. f80
// is x87's format, so this case runs on x86 hosts only; the other float types
// are in float_literal_rounded_run.k, which runs everywhere.

import std::io

fn main() -> i32 {
    var bad = 0

    var h: f80 = 1e-5000
    if h != 0.0 {
        io::println("zero f80")
        bad += 1
    }

    io::println(f"bad {bad}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --implicit-check-not="warning [C"
// RUN: %t.exe | %FileCheck %s
// BUILD: warning [SC001W]: literal '1e-5000' rounds to 0.0 at 'f80'
// CHECK: bad 0
