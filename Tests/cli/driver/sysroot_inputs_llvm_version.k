// Every sysroot recipe carries the LLVM version of the Lib/llvm-runtimes pin,
// and the script that writes them names it once, so an LLVM bump edits one line.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 -B %S/inputs/sysroot_inputs_llvm_version/check.py %S/../../.. | %FileCheck %s
// CHECK: version matches pin: True
// CHECK-NEXT: recipes carry it: True
// CHECK-NEXT: written in the script: 1
