// The per-user object store is shared by every checkout a user builds, and
// without -g an object can still hold a user header's path: `__FILE__` in
// an inline function of an ffi-imported header. Two copies of one program
// at paths of different lengths, built against one store: the second
// compiles its own unit (its builtin units are still reused), and prints
// the length of its own header's path, as a build without the store does.
// A --cache-dir store keys a header by file name and content, so a moved
// tree hits there (incremental_relocatable.k).

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cp -r %S/inputs/object_store_path %t.d/a && cp -r %S/inputs/object_store_path %t.d/bbbbbbbbbbbbbbbb
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %t.d/a/inc %t.d/a/main.k -o %t.d/a.exe
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k -o %t.d/b.exe -v 2>&1 | %FileCheck %s
// CHECK-DAG: incremental: reused builtin::
// CHECK-DAG: incremental: compiling {{.*}}::main (
// CHECK: linked {{.*}}b.exe
// RUN: env KAIRO_NO_CACHE=1 %kairo -I %t.d/bbbbbbbbbbbbbbbb/inc %t.d/bbbbbbbbbbbbbbbb/main.k -o %t.d/b0.exe
// RUN: %t.d/a.exe > %t.d/a.out && %t.d/b.exe > %t.d/b.out && %t.d/b0.exe > %t.d/b0.out
// RUN: cmp %t.d/b.out %t.d/b0.out
// RUN: not cmp -s %t.d/a.out %t.d/b.out
// RUN: rm -rf %t.d
