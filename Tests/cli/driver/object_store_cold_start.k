// lit clears each test's object store (%t.store) before the RUN lines, so a
// test that turns caches back on starts cold on every lit run: it never reads
// objects its own earlier run stored. This test leaves its store behind on
// purpose; the next run's first build must still compile every module.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: test "$KAIRO_OBJECT_STORE" = "%t.store"
// RUN: test ! -e %t.store
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/inputs/object_store_isolation/Shared.k -o %t.d/p1 -v 2>&1 | %FileCheck %s --check-prefix=COLD --implicit-check-not='incremental: reused'
// COLD: incremental: compiling
// COLD: linked {{.*}}p1
// RUN: test -n "$(find %t.store -path '*kairo-cache-v*/objects/*.o')"
