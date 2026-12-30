// A second run with the same --cache-dir leaves the object of a file that did not change
// in place, the same file on disk, and says what changed in the one it compiles.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental %t.d/s
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/prog --cache-dir %t.d/c
// RUN: ls -i %t.d/c/main.o > %t.d/main1 && ls -i %t.d/c/util.o > %t.d/util1
// RUN: sed -e 's/x \* 3/x * 4/' %t.d/s/util.k > %t.d/u && mv %t.d/u %t.d/s/util.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/prog --cache-dir %t.d/c -v 2>&1 | %FileCheck %s
// CHECK: incremental: compiling util (changed: stream)
// RUN: ls -i %t.d/c/main.o > %t.d/main2 && ls -i %t.d/c/util.o > %t.d/util2
// RUN: cmp %t.d/main1 %t.d/main2
// RUN: not cmp %t.d/util1 %t.d/util2
// RUN: %t.d/prog; test $? -eq 9
