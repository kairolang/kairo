// build_llvm.py's macOS staging never writes into the tree of the compiler in use
// (--kairo): refuse_seed_tree refuses that tree and accepts any other.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/build_llvm_seed_tree/check.py %S/../../.. 2>/dev/null | %FileCheck %s
// CHECK: KBLD_SEED same tree refused: True
// CHECK-NEXT: KBLD_SEED other tree refused: False
// CHECK-NEXT: KAIRO_SEED same tree refused: True
// CHECK-NEXT: KAIRO_SEED other tree refused: False
