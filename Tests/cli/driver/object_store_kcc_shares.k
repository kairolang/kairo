// kairo and kcc of one build carry one build id, so they key the object
// store the same: one store directory for both, and kcc building a program
// after kairo reuses the builtin units kairo stored. (kcc's graph holds a few
// library modules more than kairo's, which it compiles.)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/a
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kcc %S/inputs/object_store/Hello.k -o %t.d/b -Xkairo -v 2>&1 | %FileCheck %s
// CHECK: incremental: reused builtin::
// RUN: %t.d/b | %FileCheck %s --check-prefix=OUT
// OUT: hello
// RUN: python3 %S/inputs/object_store/store.py count '%t.d/store/kairo-cache-v*/*/objects' 1
// RUN: rm -rf %t.d
