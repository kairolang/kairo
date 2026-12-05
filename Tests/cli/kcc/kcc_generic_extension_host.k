// A C++ host calls the methods of a generic extension (`extend <T> Pair<T>`,
// inputs/generic_extension_host) as static functions of the companion struct
// `__kairo_ext_Pair`, taking the receiver's address: through kcc's
// `#include "pairext.k"`, on an instance Kairo makes and on one only the host
// makes, and through the header --emit-headers writes.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: rm -f %t.exe
// RUN: %kcc %S/inputs/generic_extension_host/pair_main.cpp -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      first 3 empty 0 sum 7
// CHECK-NEXT: ptr 3
// CHECK-NEXT: double 1.5 empty 0
// CHECK-EMPTY:
// RUN: %kairo -I %S/inputs/generic_extension_host %S/inputs/generic_extension_host/pairext.k --type-check-only --emit-headers %t.d/h
// RUN: %kcc -std=c++23 -fsyntax-only -I %t.d/h %S/inputs/generic_extension_host/use.cc
