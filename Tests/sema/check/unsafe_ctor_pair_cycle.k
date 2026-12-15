// A safe and an unsafe constructor of a class in a file on an import cycle,
// called from the other file and from its own: each call builds with the
// constructor it names, whichever file of the cycle is lowered first. Both
// command-line orders.

// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/unsafe_ctor_pair_cycle && %kairo x.k y.k -o %t.d/xy.exe --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.d/xy.exe | %FileCheck %s
// RUN: cd %S/inputs/unsafe_ctor_pair_cycle && %kairo y.k x.k -o %t.d/yx.exe --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.d/yx.exe | %FileCheck %s
// DIAG: warning [R058W]: import cycle:
// CHECK: safe 1
// CHECK-NEXT: unsafe 2
// CHECK-NEXT: unsafe 3
// CHECK-NEXT: 1 102 103
