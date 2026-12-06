// With --param cache=1 lit leaves KAIRO_NO_CACHE unset and the run's own
// KAIRO_CACHE_DIR is the one the compiler fills.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: caches, default-sysroot
// RUN: test -z "$KAIRO_NO_CACHE"
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --cache-dir %t.d/o -o %t.d/p
// RUN: test -n "$(find "$KAIRO_CACHE_DIR" -type f)"
