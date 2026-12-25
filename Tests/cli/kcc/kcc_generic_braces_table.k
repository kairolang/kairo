// Tables of numbers in braces of a generic body, where a C++ file makes the
// instances: each number in the field's own type, and no warning that the C++
// file's flags turn into an error.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -Werror=c99-designator -Werror=missing-braces %S/inputs/generic_braces_table/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      braces 0.10000000149011612 0.10000000149011612 63.099998474121094 63.099998474121094 -200 128 65536 1 3
// CHECK-NEXT: braces 0.10000000000000001 0.10000000000000001 63.100000000000001 63.100000000000001 -200 128 65536 4 6
// CHECK-NEXT: named 0.10000000149011612 0.10000000149011612 63.099998474121094 63.099998474121094 -200 128 65536 7 9
// CHECK-NEXT: named 0.10000000000000001 0.10000000000000001 63.100000000000001 63.100000000000001 -200 128 65536 10 12
