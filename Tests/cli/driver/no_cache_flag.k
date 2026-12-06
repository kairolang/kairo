// --no-cache bypasses every persistent cache for reads and writes: with a
// warm cache directory whose runtime objects are damaged, a run that read the
// cache would use them, and one that wrote would repair them. This run does
// neither, and a cold cache directory stays empty. The program's own objects
// still go where --cache-dir says.

fn main() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env -u KAIRO_NO_CACHE KAIRO_CACHE_DIR=%t.d/warm %kairo %s --cache-dir %t.d/o1 -o %t.d/p1
// RUN: test -n "$(find %t.d/warm -type f)"
// RUN: find %t.d/warm/rt -name '*.o' -exec sh -c 'echo damaged > "$1"' _ {} \;
// RUN: find %t.d/warm -type f | sort | xargs cksum > %t.d/before.txt
// RUN: env -u KAIRO_NO_CACHE KAIRO_CACHE_DIR=%t.d/warm %kairo %s --no-cache --cache-dir %t.d/o2 -o %t.d/p2
// RUN: %t.d/p2; test $? -eq 7
// RUN: find %t.d/warm -type f | sort | xargs cksum > %t.d/after.txt
// RUN: diff %t.d/before.txt %t.d/after.txt
// RUN: test -n "$(find %t.d/o2 -name '*.o')"
// RUN: env -u KAIRO_NO_CACHE KAIRO_CACHE_DIR=%t.d/cold %kairo %s --no-cache --cache-dir %t.d/o3 -o %t.d/p3
// RUN: test -z "$(find %t.d/cold -type f 2>/dev/null)"
