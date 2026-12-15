// Under -O3 and -O4 the runtime's C objects are bitcode for the link-time
// optimizer. A cached one is taken like a native object: the second link at
// that level hits every entry and the program still runs.
// KAIRO_CACHE_DIR points at %t, so the test never touches a real cache.

fn main() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, host-linux
// RUN: rm -rf %t.c && mkdir -p %t.c
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %s -o %t.exe -O3 -v 2>&1 | %FileCheck %s --check-prefix=COLD
// COLD:     runtime cache miss: {{.*}}.tmp.c/rt/mimalloc-{{[0-9A-F]+}}-{{[0-9A-F]+}}.o
// COLD-NOT: runtime cache hit
// RUN: head -c 2 %t.c/rt/mimalloc-*.o | grep -q BC
// RUN: rm -f %t.exe
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %s -o %t.exe -O3 -v 2>&1 | %FileCheck %s --check-prefix=WARM
// WARM:     runtime cache hit: {{.*}}.tmp.c/rt/mimalloc-{{[0-9A-F]+}}-{{[0-9A-F]+}}.o
// WARM-NOT: runtime cache miss
// RUN: %t.exe; test $? -eq 7

// The same at -O4 (full link-time optimization).
// RUN: rm -f %t.exe
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %s -o %t.exe -O4 -v 2>&1 | %FileCheck %s --check-prefix=COLD4
// COLD4:    runtime cache {{hit|miss}}: {{.*}}.tmp.c/rt/mimalloc-
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %s -o %t.exe -O4 -v 2>&1 | %FileCheck %s --check-prefix=WARM
// RUN: %t.exe; test $? -eq 7
