// Kairo's '<=>' on numbers, written out and through an 'Ord' bound, works in
// a C++ file that does not include <compare>: the generic is instantiated
// there (inputs/ordering_no_compare/).
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -std=c++23 %S/inputs/ordering_no_compare/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      bigger 1 0 0 1
// CHECK-NEXT: order -1 0 1
// CHECK-NEXT: wide -1 1
// CHECK-NEXT: nan 0
