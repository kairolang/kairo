// Thin LTO names a local another module takes over after the hash of the
// module that defines it. The object cache's record, which holds the
// compiler's version and build and a hash of the options, is kept outside
// the module: one source built in two directories, by compilers that differ
// only in their version, gives the same program, symbol names included, and
// the one a build without the cache gives. The bitcode object still carries
// its record, so the next build reuses it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental_thin_lto %t.d/a && cp -r %t.d/a %t.d/b
// RUN: env KAIRO_NO_CACHE=0 %kairo --target=x86_64-linux-musl -O3 -I %t.d/a --remap-path-prefix=%t.d/a=/src %t.d/a/main.k -o %t.d/a/prog --cache-dir %t.d/a/c --print-stats 2>&1 | %FileCheck %s --check-prefix=FIRST
// FIRST: [stats] incremental: 0 reused, {{[1-9][0-9]*}} compiled, {{[1-9][0-9]*}} stored
// The static of box's function is one of the locals thin LTO renames.
// RUN: %nm %t.d/a/prog | %FileCheck %s --check-prefix=NAME
// NAME: total.llvm.
// RUN: env KAIRO_NO_CACHE=0 KAIRO_TEST_VERSION=9.9.9 %kairo --target=x86_64-linux-musl -O3 -I %t.d/b --remap-path-prefix=%t.d/b=/src %t.d/b/main.k -o %t.d/b/prog --cache-dir %t.d/b/c
// RUN: cmp %t.d/a/prog %t.d/b/prog
// RUN: %kairo --target=x86_64-linux-musl -O3 -I %t.d/a --remap-path-prefix=%t.d/a=/src %t.d/a/main.k -o %t.d/a/plain --no-cache
// RUN: cmp %t.d/a/prog %t.d/a/plain
//
// Only the store, so every object comes from an entry's own record.
// RUN: mkdir -p %t.d/s && cp -r %t.d/a/c/kairo-cache-v* %t.d/s/
// RUN: env KAIRO_NO_CACHE=0 %kairo --target=x86_64-linux-musl -O3 -I %t.d/a --remap-path-prefix=%t.d/a=/src %t.d/a/main.k -o %t.d/a/again --cache-dir %t.d/s --print-stats 2>&1 | %FileCheck %s --check-prefix=AGAIN
// AGAIN: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: cmp %t.d/a/prog %t.d/a/again
// RUN: rm -rf %t.d
