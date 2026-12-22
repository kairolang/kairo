// The time limit of the QEMU runners (Tests/lit-tools/qemu_limit.py): N seconds
// of the program's own processor time, and ten times N on the clock for one
// that halts. A program that ends by itself hits neither.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux
// RUN: python3 %S/inputs/qemu_limit/check.py %S/../../../Tests/lit-tools | %FileCheck %s
// CHECK: spin: timed out on processor time: {{.*}}(limit 2 s), {{.*}}(limit 200 s) | a
// CHECK-NEXT: spin behind a wrapper: timed out on processor time:
// CHECK-NEXT: halt: timed out on the clock: {{.*}}(limit 1 s), {{.*}}(limit 10 s) | b
// CHECK-NEXT: ends: None | c
// CHECK-NEXT: fails: None |
