// --print-ir writes each TU's stream to stdout in TU order whatever the
// worker count, the backend fans out while it prints and the bytes are
// the ones a single worker writes

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --print-ir --threads=1 -c -o %t.d/a.o > %t.d/one
// RUN: %kairo %s --print-ir --threads=4 --time-passes -c -o %t.d/a.o > %t.d/four 2> %t.d/report
// RUN: cmp %t.d/one %t.d/four
// several workers ran the backend, its timing rows include their join
// RUN: %FileCheck %s --input-file=%t.d/report
// CHECK: pool 4
// CHECK: Backend
// CHECK: {{ }}Join  [idle]
