// A program with no lane type or form and no float `+ - * /` in a constant
// expression gets neither the lane helpers nor the eval float routines,
// though it has eval contexts and float arithmetic at run time.

import std::io

eval N: i32 = 6 * 7

fn area(r: f64) -> f64 {
    return r * r * 3.0
}

fn main() -> i32 {
    eval if N > 40 {
        io::println(f"{area(2.0)}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// A Windows std::io uses lanes itself (its text conversion), so the preamble
// is read for a Linux target there.
// RUN: %kairo %s %if host-windows %{--target=x86_64-unknown-linux-gnu%} --type-check-only --print-cxx | %FileCheck %s
// CHECK-NOT: {{__kairo_l(v|m|q|ql|fop|fopa|sffma|sfdiv|fsp)[ <(]}}
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 12
