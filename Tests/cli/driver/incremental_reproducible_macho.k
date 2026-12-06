// A Mach-O program links to the same bytes with or without the object
// cache (Compiler/Spec/Incremental.md): the cache record each object
// carries is a debug section in __DWARF, which ld64.lld leaves out of the
// link. The outputs share a file name because ld64.lld hashes the name
// into LC_UUID and the code signature names the file.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-arm64-macosx, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d/x %t.d/y %t.d/z && cp -r %S/inputs/incremental %t.d/s
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --target=arm64-apple-macosx11.0 -I %t.d/s %t.d/s/main.k -o %t.d/x/prog --cache-dir %t.d/c
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --target=arm64-apple-macosx11.0 -I %t.d/s %t.d/s/main.k -o %t.d/y/prog --cache-dir %t.d/c --print-stats 2>&1 | %FileCheck %s
// CHECK: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: cmp %t.d/x/prog %t.d/y/prog
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --target=arm64-apple-macosx11.0 -I %t.d/s %t.d/s/main.k -o %t.d/z/prog
// RUN: cmp %t.d/z/prog %t.d/x/prog
// RUN: %objdump -h %t.d/c/main.o | %FileCheck %s --check-prefix=OBJ
// OBJ: __cache
// RUN: %objdump -h %t.d/y/prog | %FileCheck %s --check-prefix=BIN
// BIN-NOT: __cache
