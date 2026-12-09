// A release compiler keys its objects on its build id too, not only on its
// version: a rebuilt or patched compiler that reports the same release
// version never reads the objects another stored. KAIRO_TEST_VERSION gives
// both compilers a release version (no "+dev"); the second is a copy of the
// one under test whose embedded build id differs, and compiles every
// builtin unit again.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/object_store/store.py clone %kairo_bin %t.d/tree
// RUN: env KAIRO_NO_CACHE=0 KAIRO_TEST_VERSION=kairo-0.3.2 KAIRO_CACHE_DIR=%t.d/store %kairo %s -o %t.d/a
// RUN: set -- %kairo && shift && env KAIRO_NO_CACHE=0 KAIRO_TEST_VERSION=kairo-0.3.2 KAIRO_CACHE_DIR=%t.d/store %t.d/tree/bin/kairo "$@" %s -o %t.d/b -v 2>&1 | %FileCheck %s --implicit-check-not='incremental: reused'
// CHECK: incremental: compiling builtin::
// CHECK: linked {{.*}}b
// RUN: %t.d/b
// RUN: python3 %S/inputs/object_store/store.py count '%t.d/store/kairo-cache-v*/*/objects' 2
// RUN: rm -rf %t.d
