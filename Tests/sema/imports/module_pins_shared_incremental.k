// An incremental run whose graph a file joins by gaining a pin is a miss
// (inputs/module_pins_shared_incr): sub/second.k is no file of the first
// run's graph, and an edit that leaves its pin alone keeps the hit. Both
// files of the module then have a record of their own, so a run after an
// edit of one re-checks by that file's record and the unchanged rerun hits.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/module_pins_shared_incr %t.d/s
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 %kairo main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=FIRST
// FIRST: incremental: miss: no record
// RUN: printf '\npub struct More {}\n' >> %t.d/s/sub/second.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 %kairo main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=HIT
// HIT: incremental: hit, {{[0-9]+}} modules
//
// RUN: printf 'module part\n\npub fn two() -> i32 { return 2 }\n' > %t.d/s/sub/second.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 %kairo main.k -o a --cache-dir ../c --incremental-sema --print-incr-status 2>&1 | %FileCheck %s --check-prefix=PIN
// PIN: incremental: miss: pin changed: {{.*}}second.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 %kairo main.k -o a --cache-dir ../c --incremental-sema --incr-verify --print-incr-status 2>&1 | %FileCheck %s --check-prefix=VERIFY
// VERIFY: incremental: hit, {{[0-9]+}} modules, verified
//
// RUN: printf 'module part\n\npub fn one() -> i32 { return 3 }\n' > %t.d/s/first.k
// RUN: cd %t.d/s && env KAIRO_NO_CACHE=0 %kairo main.k -o a --cache-dir ../c --incremental-sema --incr-verify --print-incr-status 2>&1 | %FileCheck %s --check-prefix=EDIT
// EDIT: incremental: miss: changed: {{.*}}first.k
// EDIT-NOT: error
// RUN: %t.d/s/a; test $? -eq 3
