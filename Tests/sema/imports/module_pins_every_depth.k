// Files that pin one module path are found at every depth of a search
// directory, and what a run finds does not depend on the cache: without one,
// with an empty one, with a filled one, with a damaged one, with one that
// cannot be written, and with two compilers filling one at the same time.
//
//   p/a.k, p/src/b.k, p/src/one/two/three/four/c.k   pin `far::away`
//   p/src/one/late.k                                 pins it from the second half on

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/p/src/one/two/three/four
// RUN: printf 'import far::away\n\nfn main() -> i32 { return away::a() + away::b() + away::c() }\n' > %t.d/p/main.k
// RUN: printf 'module far::away\n\npub fn a() -> i32 { return 1 }\n' > %t.d/p/a.k
// RUN: printf 'module far::away\n\npub fn b() -> i32 { return 2 }\n' > %t.d/p/src/b.k
// RUN: printf 'module far::away\n\npub fn c() -> i32 { return 3 }\n' > %t.d/p/src/one/two/three/four/c.k
//
// RUN: cd %t.d/p && %kairo main.k --type-check-only
//
// A fact about a file is stored only when the file is older than the clock's
// resolution, so the runs below read a filled index from here on.
// RUN: sleep 3
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
// RUN: ls %t.d/cache/imports | %FileCheck %s --check-prefix=STORED
// STORED: .idx
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
//
// RUN: for f in %t.d/cache/imports/*.idx; do printf 'x' | dd of=$f bs=1 seek=200 conv=notrunc 2> /dev/null; done
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
// RUN: for f in %t.d/cache/imports/*.idx; do : > $f; done
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
//
// RUN: printf 'a file' > %t.d/no-dir
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/no-dir %kairo main.k --type-check-only
//
// RUN: cd %t.d/p && export KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/both && { %kairo main.k --type-check-only & one=$!; %kairo main.k --type-check-only & two=$!; wait $one && wait $two; }
//
// A file that gains the pin joins, one of the same size and time that loses it
// leaves.
// RUN: printf 'module far::away\n\npub fn b() -> i32 { return 9 }\n' > %t.d/p/src/one/late.k
// RUN: cd %t.d/p && { env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LATE
// LATE: main.k:1:1: error [R029E]: 'b' is defined in two files of module 'far::away'
// RUN: cp -p %t.d/p/src/one/late.k %t.d/late.k && printf 'module far::beef\n\npub fn b() -> i32 { return 9 }\n' > %t.d/p/src/one/late.k && touch -r %t.d/late.k %t.d/p/src/one/late.k
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
