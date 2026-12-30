// An incremental run records a pinned file that an import passed over on the
// way to the file that has the path: without its pin that file has the path
// too, so an edit of it is a miss, though it is no file of the program.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/s/vec %t.d/s/other/vec
// RUN: printf 'import vec::dot\n\nfn main() -> i32 { return dot::zero() }\n' > %t.d/s/main.k
// RUN: printf 'module math::vec\n\npub fn zero() -> i32 { return 1 }\n' > %t.d/s/vec/dot.k
// RUN: printf 'pub fn zero() -> i32 { return 0 }\n' > %t.d/s/other/vec/dot.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo -I other main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=FIRST
// FIRST: incremental: miss: no record
//
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo -I other main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=HIT
// HIT: incremental: hit, {{[0-9]+}} modules
//
// RUN: printf 'pub fn zero() -> i32 { return 1 }\n' > %t.d/s/vec/dot.k
// RUN: cd %t.d/s && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo -I other main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 || true; } | %FileCheck %s --check-prefix=EDIT
// EDIT-DAG: incremental: miss: {{.*}}vec/dot.k
// EDIT-DAG: main.k:1:1: error [R017E]: ambiguous import 'vec::dot'
//
// So does the directory where a file of the path's own name would lie: a file
// added there has the path too, though the pinned one answered before.
// RUN: mkdir -p %t.d/n/taken
// RUN: printf 'import taken::name\n\nfn main() -> i32 { return name::zero() }\n' > %t.d/n/main.k
// RUN: printf 'module taken::name\n\npub fn zero() -> i32 { return 0 }\n' > %t.d/n/elsewhere.k
// RUN: cd %t.d/n && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../d --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=FIRST
// RUN: cd %t.d/n && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../d --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=HIT
// RUN: printf 'pub fn zero() -> i32 { return 0 }\n' > %t.d/n/taken/name.k
// RUN: cd %t.d/n && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../d --incremental-sema --print-incr-status 2>&1 || true; } | %FileCheck %s --check-prefix=ADDED
// ADDED: incremental: miss: graph changed: {{.*}}taken
//
// And the directory of the path's last name, which can come to hold a module.k.
// RUN: mkdir -p %t.d/m/taken/name
// RUN: cp %t.d/n/main.k %t.d/n/elsewhere.k %t.d/m
// RUN: cd %t.d/m && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../e --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=FIRST
// RUN: cd %t.d/m && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../e --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=HIT
// RUN: printf 'pub fn zero() -> i32 { return 0 }\n' > %t.d/m/taken/name/module.k
// RUN: cd %t.d/m && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k -o a --cache-dir ../e --incremental-sema --print-incr-status 2>&1 || true; } | %FileCheck %s --check-prefix=MODULE
// MODULE: incremental: miss: graph changed: {{.*}}taken/name
