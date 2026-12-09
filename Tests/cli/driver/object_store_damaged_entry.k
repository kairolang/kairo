// A store entry is served only when every byte is the one stored: its
// trailer gives the object's length and hash. Each entry is damaged in
// place, one byte of its code changed and its size, section table and record
// left whole, so the record still names the key; the next build takes none
// of them, compiles every unit again, and the program runs.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/a
// RUN: python3 %S/inputs/object_store/store.py damage '%t.d/store/kairo-cache-v*/*/objects/*.o'
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/b -v 2>&1 | %FileCheck %s --implicit-check-not='incremental: reused'
// CHECK: incremental: compiling builtin::
// CHECK: linked {{.*}}b
// RUN: %t.d/b | %FileCheck %s --check-prefix=OUT
// OUT: hello
// RUN: rm -rf %t.d
