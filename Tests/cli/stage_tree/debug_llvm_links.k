// Scripts/stage_tree.py hard-links the LLVM build's clang, lld and llvm-* tools
// and the resource dir into a debug tree, wherever the tree sits, and copies
// when the two are on different filesystems (a symlink would break relocation).
// inputs/debug_llvm_links/check.py runs link_llvm and copy_file.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/debug_llvm_links/check.py %S/../../../Scripts | %FileCheck %s
// CHECK: debug: True
// CHECK-NEXT: release: False
// CHECK-NEXT: debug forced off: False
// CHECK-NEXT: linked: True
// CHECK-NEXT: fallback copy: True x
// CHECK-NEXT: restage: new True
