// build.py's llvm_major answers 0 for a checkout with no build/llvm (only shipping
// cross trees), so the stale-host-LLVM guard in main() runs and names the shipping
// tree instead of raising FileNotFoundError.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/build_llvm_major/check.py %S/../../.. %t.d | %FileCheck %s
// CHECK: missing: 0
// CHECK-NEXT: present: 23
