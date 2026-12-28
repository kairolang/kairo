// Numbers in braces of a generic body that each specialization works out in the type of
// its field, where a C++ file makes the instances: no value for another type of the
// field leaves a warning, and -Werror takes the file.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -Werror %S/inputs/generic_braces_forms/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      whole 2147483647 6 2147483649 6
// CHECK-NEXT: part 2 2 8
// CHECK-NEXT: part 2.5 2.5 8
