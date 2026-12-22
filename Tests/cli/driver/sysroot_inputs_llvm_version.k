// The sysroot recipes take llvm_version from the Lib/llvm-runtimes pin, so an
// LLVM bump needs no edit to the script that writes them.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 -B %S/inputs/sysroot_inputs_llvm_version/check.py %S/../../.. | %FileCheck %s
// CHECK: version matches pin: True
// CHECK-NEXT: recipes carry it: True
// CHECK-NEXT: literal in script: False
