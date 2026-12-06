// A PE program links to the same bytes every time, with or without the
// object cache (Compiler/Spec/Incremental.md): lld-link would otherwise
// stamp the COFF header and the debug directory with the time of the link.
// SOURCE_DATE_EPOCH stands in for that clock here, since lld-link stamps it
// when no flag sets the timestamp, so each link gets a different one.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental %t.d/s
// RUN: cd %t.d && env SOURCE_DATE_EPOCH=1000 env KAIRO_NO_CACHE=0 %kairo --target=x86_64-windows-gnu -I %t.d/s %t.d/s/main.k -o %t.d/a1 --cache-dir %t.d/c
// RUN: cd %t.d && env SOURCE_DATE_EPOCH=2000 env KAIRO_NO_CACHE=0 %kairo --target=x86_64-windows-gnu -I %t.d/s %t.d/s/main.k -o %t.d/a2 --cache-dir %t.d/c --print-stats 2>&1 | %FileCheck %s
// CHECK: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: cmp %t.d/a1 %t.d/a2
// RUN: cd %t.d && env SOURCE_DATE_EPOCH=3000 env KAIRO_NO_CACHE=0 %kairo --target=x86_64-windows-gnu -I %t.d/s %t.d/s/main.k -o %t.d/a0
// RUN: cmp %t.d/a0 %t.d/a1
