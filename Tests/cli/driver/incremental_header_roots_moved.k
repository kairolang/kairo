// Without -g an object key names each header by file name and content, so
// moving one include root past another (the path order of the two headers
// flips; names and contents stay) reuses every object.

// --- lit wiring -----------------------------------------------------------
// Compiled from %t.d, as the incremental_*.k tests are (incremental_noop.k
// says why).
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental_header_roots/. %t.d/
// RUN: rm -f %t.d/a1 %t.d/a2
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s -I %t.d/m -I %t.d/n %t.d/s/main.k -o %t.d/a1 --cache-dir %t.d/c
// RUN: %t.d/a1
//
// m/ sorted before n/; z/ sorts after it.
// RUN: mv %t.d/m %t.d/z
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s -I %t.d/z -I %t.d/n %t.d/s/main.k -o %t.d/a2 --cache-dir %t.d/c --print-stats -v 2>&1 | %FileCheck %s
// CHECK-NOT: incremental: compiling
// CHECK: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: %t.d/a2
