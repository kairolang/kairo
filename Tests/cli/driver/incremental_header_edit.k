// A C header edited between two compiles: the second compile sees the edit,
// with no cache, with the object cache and with the incremental Sema cache.
// The header PCHs are built in memory by each compile and never kept, so
// nothing about them carries over from one compile to the next.
//
// The first two edits keep the header's size and its modification time: no
// cache and the object cache (keyed on header content) must still see them.
// The incremental Sema cache trusts an unchanged size and mtime, so an edit
// that keeps both is seen only under --incr-paranoid; an edit that moves the
// mtime is seen without it.

ffi "c" import "edited.h"

fn main() -> i32 {
    return answer()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/inc
//
// No cache.
// RUN: printf 'static inline int answer(void) { return 1; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2001-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p1 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p1
// RUN: %t.d/p1; test $? -eq 1
// RUN: printf 'static inline int answer(void) { return 5; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2001-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p1 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p1
// RUN: %t.d/p1; test $? -eq 5
//
// The object cache: the edit recompiles the TU that imports the header.
// RUN: printf 'static inline int answer(void) { return 1; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2001-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p2 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p2 --cache-dir %t.d/c
// RUN: %t.d/p2; test $? -eq 1
// RUN: printf 'static inline int answer(void) { return 6; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2001-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p2 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p2 --cache-dir %t.d/c --print-stats 2>&1 | %FileCheck %s --check-prefix=OBJ
// OBJ: [stats] incremental: {{[0-9]+}} reused, 1 compiled, 1 stored
// RUN: %t.d/p2; test $? -eq 6
//
// The incremental Sema cache: a hit before the edit, a miss naming the header
// after it.
// RUN: printf 'static inline int answer(void) { return 1; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2001-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p3 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p3 --cache-dir %t.d/s --incremental-sema
// RUN: rm -f %t.d/p3 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p3 --cache-dir %t.d/s --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// HIT: incremental: hit,
// RUN: %t.d/p3; test $? -eq 1
// RUN: printf 'static inline int answer(void) { return 7; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2001-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p3 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p3 --cache-dir %t.d/s --incremental-sema --incr-paranoid --print-incr-status | %FileCheck %s --check-prefix=SEMA
// RUN: %t.d/p3; test $? -eq 7
// RUN: printf 'static inline int answer(void) { return 8; }\n' > %t.d/inc/edited.h
// RUN: touch -d '2002-01-01 00:00:00' %t.d/inc/edited.h
// RUN: rm -f %t.d/p3 && env KAIRO_NO_CACHE=0 %kairo %s -I %t.d/inc -o %t.d/p3 --cache-dir %t.d/s --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=SEMA
// RUN: %t.d/p3; test $? -eq 8
// SEMA: incremental: miss: changed: {{.*}}inc/edited.h
