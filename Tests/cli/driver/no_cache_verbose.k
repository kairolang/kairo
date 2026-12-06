// -v says caches are off, for the flag and for the environment form, and says
// nothing when they are on.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env -u KAIRO_NO_CACHE %kairo %s -v --no-cache --cache-dir %t.d/o1 -o %t.d/p1 2>&1 | %FileCheck %s --check-prefix=OFF
// RUN: env KAIRO_NO_CACHE=1 %kairo %s -v --cache-dir %t.d/o2 -o %t.d/p2 2>&1 | %FileCheck %s --check-prefix=OFF
// RUN: env -u KAIRO_NO_CACHE KAIRO_CACHE_DIR=%t.d/c %kairo %s -v --cache-dir %t.d/o3 -o %t.d/p3 2>&1 | %FileCheck %s --check-prefix=ON --implicit-check-not='caches off'
// OFF: caches off: persistent caches and precompiled libraries are bypassed
// ON: compilation:
