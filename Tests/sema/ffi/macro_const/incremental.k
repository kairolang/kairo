// A file that reads only a header's macros depends on that header: when
// the macro's value changes, the file is compiled again and the program
// reads the new value.

// --- lit wiring -----------------------------------------------------------
// Compiled from %t.d, as the incremental_*.k tests are.
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental %t.d/s
// RUN: rm -f %t.d/a1 %t.d/a2
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/a1 --cache-dir %t.d/c
// RUN: %t.d/a1; test $? -eq 4
// RUN: sed -e 's/DEV_BASE 4000/DEV_BASE 5000/' %t.d/s/dev.h > %t.d/h && mv %t.d/h %t.d/s/dev.h
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/a2 --cache-dir %t.d/c --print-stats -v 2>&1 | %FileCheck %s
// CHECK: incremental: compiling main (changed: headers)
// CHECK: [stats] incremental: {{[1-9][0-9]*}} reused, 1 compiled, 1 stored
// RUN: %t.d/a2; test $? -eq 5
