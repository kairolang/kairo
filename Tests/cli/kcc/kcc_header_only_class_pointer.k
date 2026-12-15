// A class a header only declares (inputs/header_only_class: counter.hh
// forward-declares `Counter`, counter.cpp defines it). Kairo sees an
// incomplete class, holds it through a pointer and passes it to the
// functions the header declares for it; the linked C++ file owns the
// definition. Two bumps leave the count at 2, which the program prints.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kairo %S/inputs/header_only_class/main.k %S/inputs/header_only_class/counter.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK: 2
