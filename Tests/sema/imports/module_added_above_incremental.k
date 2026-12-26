// The walk up to a file's module.k goes on past the search root. An incremental
// run records each directory of that walk that had none: a module.k made there
// is the module of the files below it, so `module::dep` names another file. The
// file removed again, the first answer is back.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/p/q/inner
// RUN: echo 'module root_lib' > %t.d/p/module.k
// RUN: printf 'pub fn zero() -> i32 {\n    return 3\n}\n' > %t.d/p/dep.k
// RUN: printf 'pub fn zero() -> i32 {\n    return 7\n}\n' > %t.d/p/q/dep.k
// RUN: printf 'import module::dep\n\nfn main() -> i32 {\n    return dep::zero()\n}\n' > %t.d/p/q/inner/main.k
// RUN: cd %t.d/p/q/inner && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir %t.d/c --incremental-sema --print-incr-status 2>&1 && ./a; echo "returns $?"; } | %FileCheck %s --check-prefix=FIRST
// FIRST: incremental: miss: no record
// FIRST: returns 3
//
// RUN: cd %t.d/p/q/inner && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir %t.d/c --incremental-sema --print-incr-status 2>&1 && ./a; echo "returns $?"; } | %FileCheck %s --check-prefix=HIT
// HIT: incremental: hit, {{[0-9]+}} modules
// HIT: returns 3
//
// RUN: echo 'module geo' > %t.d/p/q/module.k
// RUN: cd %t.d/p/q/inner && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir %t.d/c --incremental-sema --print-incr-status 2>&1 && ./a; echo "returns $?"; } | %FileCheck %s --check-prefix=ADDED
// ADDED: incremental: miss: added: {{.*}}p/q/module.k
// ADDED: returns 7
//
// RUN: rm %t.d/p/q/module.k
// RUN: cd %t.d/p/q/inner && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir %t.d/c --incremental-sema --print-incr-status 2>&1 && ./a; echo "returns $?"; } | %FileCheck %s --check-prefix=REMOVED
// REMOVED: incremental: miss: {{.*}}p/q
// REMOVED: returns 3
