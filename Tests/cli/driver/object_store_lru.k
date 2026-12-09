// The store ages an entry from its last use, not its store: a hit refreshes
// it. Every entry Hello.k stored is made 40 days old, past the 30 days gc
// keeps an unused entry; Empty.k then reuses the builtin units, and stores
// its own unit, which runs gc. The builtin entries it used stay, and Hello.k's
// own unit, which nothing used, is gone: building Hello.k again reuses every
// builtin unit and compiles only its own.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/hello
// RUN: python3 %S/inputs/object_store/store.py age 40 '%t.d/store/kairo-cache-v*/*/objects/*'
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Empty.k -o %t.d/empty -v 2>&1 | %FileCheck %s --check-prefix=USE --implicit-check-not='incremental: compiling builtin::'
// USE: incremental: reused builtin::
// USE: linked {{.*}}empty
// RUN: python3 %S/inputs/object_store/store.py newer 1 '%t.d/store/kairo-cache-v*/*/objects/*.o'
// RUN: rm -f %t.d/hello
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/hello -v 2>&1 | %FileCheck %s --check-prefix=AGAIN --implicit-check-not='incremental: compiling builtin::'
// AGAIN-DAG: incremental: reused builtin::
// AGAIN-DAG: incremental: compiling {{.*}}Hello{{.*}} (not cached)
// AGAIN: linked {{.*}}hello
// RUN: %t.d/hello | %FileCheck %s --check-prefix=OUT
// OUT: hello
// RUN: rm -rf %t.d
