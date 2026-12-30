// A C++ file calls `c_str()` on a Kairo string it was given, and the result
// converts to `const char *` (inputs/string_c_str): for a literal, a heap
// string, a part of a string and a temporary. c_str is declared in the body of
// the class, since C++ member lookup does not reach an extension member.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/string_c_str/main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      literal
// CHECK-NEXT: built from 7, long enough to need a heap block
// CHECK-NEXT: lit 3
// CHECK-NEXT: literal
// CHECK-EMPTY:
