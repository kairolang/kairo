// An array of arrays as the start value of a field, and as an argument, in braces of
// a generic body, where a C++ file makes the instances: no warning that the C++
// file's flags turn into an error.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -Werror=c99-designator -Werror=missing-braces %S/inputs/generic_braces_nested/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      plain 63.099998474121094 63.100000000000001
// CHECK-NEXT: built 2 63.099998474121094 2 63.100000000000001
// CHECK-NEXT: mixed 63.099998474121094 63.100000000000001
// CHECK-NEXT: passed 68.5 68.5
