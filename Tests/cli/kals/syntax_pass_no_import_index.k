// The language server's syntax pass runs at every edit and reads nothing of the
// files a buffer imports, so it neither fills nor reads the index of pinned
// files: the pass leaves the cache directory without one, and a check of the
// same tree with the same cache directory stores one there.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/p/one/two
// RUN: printf 'import far::away\n\nfn main() -> i32 { return away::a() }\n' > %t.d/p/main.k
// RUN: printf 'module far::away\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/one/two/a.k
//
// A fact about a file is stored only when the file is older than the clock's
// resolution.
// RUN: sleep 3
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kals --worker %t.d/out.json --syntax-only main.k -- main.k
// RUN: %FileCheck %s --check-prefix=PASS < %t.d/out.json
// PASS: "parsed":true
// RUN: test ! -e %t.d/cache/imports
//
// RUN: cd %t.d/p && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/cache %kairo main.k --type-check-only
// RUN: ls %t.d/cache/imports | %FileCheck %s --check-prefix=STORED
// STORED: .idx
