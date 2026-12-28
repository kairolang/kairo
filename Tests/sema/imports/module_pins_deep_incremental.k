// An incremental run records which files answered each pinned path, at every
// depth: a file four directories down that gains the path is a miss, and one
// that gains a path nothing imports keeps the hit.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/s/one/two/three && cp -r %S/inputs/module_pins_shared_incr/. %t.d/s
// RUN: printf 'pub fn away() -> i32 { return 4 }\n' > %t.d/s/one/two/three/far.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=FIRST
// FIRST: incremental: miss: no record
//
// RUN: printf 'module other\n\npub fn away() -> i32 { return 4 }\n' > %t.d/s/one/two/three/far.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=HIT
// HIT: incremental: hit, {{[0-9]+}} modules
//
// RUN: printf 'module part\n\npub fn away() -> i32 { return 4 }\n' > %t.d/s/one/two/three/far.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=PIN
// PIN: incremental: miss: pin changed: {{.*}}far.k
