// Formatting a file reads nothing of the files it imports, so it neither fills
// nor reads the index of pinned files: kfmt leaves the cache directory without
// one, and a check of the same tree with the same cache directory stores one
// there.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/p/one/two
// RUN: printf 'import far::away\n\nfn main() -> i32 {\n    return away::a()\n}\n' > %t.d/p/main.k
// RUN: printf 'module far::away\n\npub fn a() -> i32 {\n    return 0\n}\n' > %t.d/p/one/two/a.k
//
// A fact about a file is stored only when the file is older than the clock's
// resolution.
// RUN: sleep 3
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kfmt --stdout main.k | %FileCheck %s --check-prefix=TEXT
// TEXT: import far::away
// RUN: test ! -e %t.d/cache/imports
//
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
// RUN: ls %t.d/cache/imports | %FileCheck %s --check-prefix=STORED
// STORED: .idx
