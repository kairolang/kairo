// A C++ file that includes a Kairo file through kcc sees a plain enum in
// the word Kairo stores it in (inputs/plain_enum_width): a closed one the
// narrowest unsigned type holding its values, an `@open` one u32. `sizeof`
// agrees on both sides, for the enum and for a record holding one, and a
// value passed across reads back.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/plain_enum_width/main.cpp -o %t.d/app 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// QUIET-NOT: {{error|warning}}
// CHECK:      Color 1 1
// CHECK-NEXT: Sig 4 4
// CHECK-NEXT: Mid 2 2
// CHECK-NEXT: Pair 2 2
// CHECK-NEXT: next 0
