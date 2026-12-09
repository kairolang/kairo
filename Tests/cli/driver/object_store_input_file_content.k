// A cc1 word that names an input file (--pass-plugin's -fpass-plugin=) is
// keyed by the file's content, not its path: the same bytes at another path
// reuse the stored object, other bytes at the first path compile it again.
// The plugin files are stand-ins; the key reads them, the compile does not
// need them to load.

pub fn answer() -> i32 { return 42 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/p1 %t.d/p2
// RUN: printf 'plugin a' > %t.d/p1/plugin.so && printf 'plugin a' > %t.d/p2/plugin.so
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -c -o %t.d/a.o --pass-plugin=%t.d/p1/plugin.so
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -c -o %t.d/b.o --pass-plugin=%t.d/p2/plugin.so -v 2>&1 | %FileCheck %s --check-prefix=MOVED --implicit-check-not='incremental: compiling'
// MOVED: incremental: reused
// RUN: printf 'plugin b' > %t.d/p1/plugin.so
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %s -c -o %t.d/c.o --pass-plugin=%t.d/p1/plugin.so -v 2>&1 | %FileCheck %s --check-prefix=EDITED --implicit-check-not='incremental: reused'
// EDITED: incremental: compiling
// RUN: rm -rf %t.d
