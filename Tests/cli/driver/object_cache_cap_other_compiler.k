// The object cache's size bound covers every compiler's objects in the
// store, not only the running one's: each compiler (and option set) stores
// under a fingerprint directory of its own, and one no compiler computes any
// more would never be swept by a run of its own. A run that stores evicts
// another fingerprint's old entries as it does its own (object_cache_cap.k).
//
// The other fingerprint is seeded with sparse files: two 1 GB entries a few
// days old and one stored now. The two old ones go, the recent one stays.

pub fn first() -> i32 { return 1 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.c %t.d && mkdir -p %t.d
// RUN: printf 'pub fn second() -> i32 { return 2 }\n' > %t.d/second.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c -o %t.d/a.o --cache-dir %t.c
// RUN: O="$(echo %t.c/kairo-cache-v*)/00000000000000000000000000000000/objects"; mkdir -p "$O"; echo "$O" > %t.d/other
// RUN: python3 %S/inputs/library_cache_cap/seed.py file "$(cat %t.d/other)"
// A different TU stores, which runs the sweep.
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/second.k -c -o %t.d/b.o --cache-dir %t.c
// RUN: test ! -e "$(cat %t.d/other)"/fakeold-1-1.o
// RUN: test ! -e "$(cat %t.d/other)"/fakeolder-1-1.o
// RUN: test -e "$(cat %t.d/other)"/fakerecent-1-1.o
// RUN: rm -rf %t.c %t.d
