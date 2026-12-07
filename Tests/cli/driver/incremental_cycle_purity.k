// One object cache serves several programs, so a function's inferred purity,
// which every TU that declares it spells, must not depend on the graph.
// A.k and B.k import each other; One.k's graph runs A's Sema first, Two.k's
// B's. Inferred purity of a callee in the same import cycle must not depend
// on which ran first, so the second run reuses A's, B's and C's objects.

// The cache is not named `c`: the working directory is an import root, and `c`
// beside C.k is a case-only clash (P002E) on a case-insensitive filesystem.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %S/inputs/cycle_purity %S/inputs/cycle_purity/One.k -o %t.d/a1 --cache-dir %t.d/cache
// RUN: %t.d/a1; test $? -eq 9
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I %S/inputs/cycle_purity %S/inputs/cycle_purity/Two.k -o %t.d/a2 --cache-dir %t.d/cache -v 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error [
// CHECK-DAG: incremental: reused A (
// CHECK-DAG: incremental: reused B (
// CHECK-DAG: incremental: reused C (
// CHECK-NOT: error [
// RUN: %t.d/a2; test $? -eq 9
