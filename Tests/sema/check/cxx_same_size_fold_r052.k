// R052E counts `usize` as the 64-bit integer where size_t is it, below a
// pointer too, and `*T` / `unsafe *T` as one C++ type: `g(*usize)` and
// `g(unsafe *u64)` are one C++ function declared twice.
// cxx_same_size_fold_near_miss.k pins the other side of the same
// comparison: the near-miss checks do not fold `usize`.
// REQUIRES: host-linux || sysroot-x86_64-linux-gnu

fn g(p: *usize) { }
fn g(p: unsafe *u64) { }

fn q(p: *usize?) { }
fn q(p: unsafe *u64) { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      cxx_same_size_fold_r052.k:9:1: error [R052E]: 'g(*usize)' and 'g(unsafe *u64)' have the same C++ signature
// DIAG-NEXT: cxx_same_size_fold_r052.k:8:1: note [R052N]: 'g(*usize)' declared here
// DIAG-NOT:  error
