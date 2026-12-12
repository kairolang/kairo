// A module's method returns a nullable of a type this file never names: a
// `string?` from an extension of `Name`, a `Family?` from a member of
// `Addr`. Naming `Name?` and `Addr` here declares those methods, and their
// result types are then complete here too, so the file compiles and runs.

import lib::*

fn main() -> i32 {
    const n: Name? = pick(0)
    if n == null {
        return 1
    }

    var a = Addr(0)
    return a.v + 7
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 7
