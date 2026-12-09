// lit gives each test its own object store (KAIRO_OBJECT_STORE=%t.store), so
// this test's first build of Shared.k is cold even when
// object_store_isolation_a.k, which builds the same file, ran first and
// stored its objects. The second build reuses this test's own.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: test "$KAIRO_OBJECT_STORE" = "%t.store"
// RUN: rm -rf %t.store %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store_isolation/Shared.k -o %t.d/p1 -v 2>&1 | %FileCheck %s --check-prefix=COLD --implicit-check-not='incremental: reused'
// COLD: incremental: compiling
// COLD: linked {{.*}}p1
// RUN: test -n "$(find %t.store -path '*kairo-cache-v*/objects/*.o')"
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store_isolation/Shared.k -o %t.d/p2 -v 2>&1 | %FileCheck %s --check-prefix=WARM --implicit-check-not='incremental: compiling'
// WARM: incremental: reused
// WARM: linked {{.*}}p2
// RUN: %t.d/p2 | %FileCheck %s --check-prefix=OUT
// OUT: shared
// RUN: rm -rf %t.store %t.d
