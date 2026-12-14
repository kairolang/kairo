// A closed plain enum stored in a byte crosses C linkage as its underlying
// integer (inputs/plain_enum_c_abi): C++ including the Kairo file through
// kcc calls the `ffi "c"` function and the `@export` one's Kairo name with
// the enum, and C calls both C names with an `unsigned char`. Every side
// reads the same values.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/plain_enum_c_abi/main.cpp %S/inputs/plain_enum_c_abi/from_c.c -o %t.d/app 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// QUIET-NOT: {{error|warning}}
// CHECK:      cxx 10 2
// CHECK-NEXT: c 20
