// A share whose runtimes recipe lacks a target is not packaged. The step that makes
// the recipe leaves a target out when it has no libc headers for it

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/inputs/package_share_targets/run.py %S/../../../Scripts %t | %FileCheck %s
// CHECK: without header roots: 24 of 42 left out
// CHECK-NEXT: whole accepted
// CHECK-NEXT: FAIL: {{.*}}runtimes-recipe lacks 2 targets (s390x-linux-gnu-glibc2.42 s390x-linux-musl): make it with
// CHECK-NEXT: short refused
