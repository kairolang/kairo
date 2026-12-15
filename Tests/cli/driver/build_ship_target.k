// build.py with no --target and no host LLVM (a checkout that keeps only the shipping cross trees)
// takes this host's shipping target and links its cross LLVM, so the plain edit loop needs no flags.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/build_ship_target/check.py %S/../../.. %t.d | %FileCheck %s
// CHECK: no tree: (None, None)
// CHECK-NEXT: ship tree: True
// CHECK-NEXT: explicit: True
// CHECK-NEXT: host llvm: (None, None)
