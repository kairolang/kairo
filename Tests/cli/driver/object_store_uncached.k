// The uncached path (a build without --cache-dir reads and writes the
// per-user store): --no-cache and
// KAIRO_NO_CACHE=1 neither read nor write the store, and a C header edited
// between two builds, its size and modification time kept, is still seen.
//
// The store holds every object of the first program, each made 40 days old.
// The uncached builds of the same program reuse nothing and touch no entry
// (a hit would refresh its age), and the store is file for file, mtime for
// mtime, what it was.

ffi "c" import "edited.h"

fn main() -> i32 {
    return answer()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/inc
// RUN: printf 'static inline int answer(void) { return 1; }\n' > %t.d/inc/edited.h
// RUN: touch -t 200101010000 %t.d/inc/edited.h
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -I %t.d/inc -o %t.d/p0
// RUN: python3 %S/inputs/object_store/store.py age 40 '%t.d/store/kairo-cache-v*/*/objects/*'
// RUN: python3 %S/inputs/object_store/store.py snapshot %t.d/store %t.d/before
//
// RUN: rm -f %t.d/p1 && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -I %t.d/inc -o %t.d/p1 --no-cache -v 2>&1 | %FileCheck %s --implicit-check-not='incremental:'
// RUN: rm -f %t.d/p2 && env KAIRO_NO_CACHE=1 KAIRO_CACHE_DIR=%t.d/store %kairo %s -I %t.d/inc -o %t.d/p2 -v 2>&1 | %FileCheck %s --implicit-check-not='incremental:'
// CHECK: linked
// RUN: %t.d/p1; test $? -eq 1
// RUN: %t.d/p2; test $? -eq 1
// RUN: python3 %S/inputs/object_store/store.py same %t.d/store %t.d/before
//
// RUN: printf 'static inline int answer(void) { return 5; }\n' > %t.d/inc/edited.h
// RUN: touch -t 200101010000 %t.d/inc/edited.h
// RUN: rm -f %t.d/p1 && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -I %t.d/inc -o %t.d/p1 --no-cache
// RUN: %t.d/p1; test $? -eq 5
// RUN: rm -f %t.d/p2 && env KAIRO_NO_CACHE=1 KAIRO_CACHE_DIR=%t.d/store %kairo %s -I %t.d/inc -o %t.d/p2
// RUN: %t.d/p2; test $? -eq 5
// RUN: python3 %S/inputs/object_store/store.py same %t.d/store %t.d/before
// RUN: rm -rf %t.d
