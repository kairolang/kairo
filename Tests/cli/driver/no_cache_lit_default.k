// lit turns caches off for every test and gives each run a KAIRO_CACHE_DIR of
// its own; --param cache=1 (or KAIRO_LIT_CACHE=1) lifts the first.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: caches
// RUN: test "$KAIRO_NO_CACHE" = 1
// RUN: test -d "$KAIRO_CACHE_DIR"
// A compile under that default writes no cache file. Its own dir: the tests
// that turn caches back on (KAIRO_NO_CACHE=0) share the run's.
// RUN: rm -rf %t.c %t.exe && mkdir -p %t.c && env KAIRO_CACHE_DIR=%t.c %kairo %s -o %t.exe
// RUN: test -z "$(find %t.c -type f)"
