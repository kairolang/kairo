// A C++ file that includes a Kairo file through kcc sees a record in the
// order Kairo stores its fields (inputs/field_order): `sizeof` is the same
// on both sides, a member is where Kairo put it, and a value built by
// member name in C++ reads back in Kairo and the other way round.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc %S/inputs/field_order/main.cpp -o %t.d/app 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// QUIET-NOT: {{error|warning}}
// CHECK:      S 16 16
// CHECK-NEXT: Node 16 16
// CHECK-NEXT: b at 0, a at 8, c at 9
// CHECK-NEXT: sum 123 456
// CHECK-NEXT: made 4 5 6
// CHECK-NEXT: weigh 110
