// --no-cache keeps a build off the object store under the cache root: the
// same build without it stores its objects there, and with it nothing is
// read or written, and the program still links and runs.

fn main() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/on %kairo %s -o %t.d/p1
// RUN: test -n "$(find %t.d/on -path '*kairo-cache-v*/objects/*.o')"
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/off %kairo %s --no-cache -o %t.d/p2
// RUN: %t.d/p2; test $? -eq 7
// RUN: test -z "$(find %t.d/off -type f 2>/dev/null)"
// RUN: rm -rf %t.d
