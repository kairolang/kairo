// KAIRO_NO_CACHE=1 is --no-cache for the environment, which kcc, kld and ksys
// read too: the same warm directory, the same damaged runtime objects, no read
// and no write. KAIRO_NO_CACHE=0 leaves caches on and repairs them.

fn main() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env -u KAIRO_NO_CACHE KAIRO_CACHE_DIR=%t.d/warm %kairo %s --cache-dir %t.d/o1 -o %t.d/p1
// RUN: find %t.d/warm/rt -name '*.o' -exec sh -c 'echo damaged > "$1"' _ {} \;
// RUN: find %t.d/warm -type f | sort | xargs cksum > %t.d/before.txt
// RUN: env KAIRO_NO_CACHE=1 KAIRO_CACHE_DIR=%t.d/warm %kairo %s --cache-dir %t.d/o2 -o %t.d/p2
// RUN: %t.d/p2; test $? -eq 7
// RUN: find %t.d/warm -type f | sort | xargs cksum > %t.d/after.txt
// RUN: diff %t.d/before.txt %t.d/after.txt
// RUN: env KAIRO_NO_CACHE=1 KAIRO_CACHE_DIR=%t.d/cold %kairo %s --cache-dir %t.d/o3 -o %t.d/p3
// RUN: test -z "$(find %t.d/cold -type f 2>/dev/null)"
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/warm %kairo %s --cache-dir %t.d/o4 -o %t.d/p4
// RUN: find %t.d/warm -type f | sort | xargs cksum > %t.d/repaired.txt
// RUN: not diff %t.d/before.txt %t.d/repaired.txt
