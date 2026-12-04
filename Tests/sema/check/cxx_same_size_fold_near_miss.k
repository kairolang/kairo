// The near-miss checks (SC001W here, SC278W asks the same comparison)
// count `*T` and `unsafe *T` as one parameter type, as R052E does, but
// never `usize` as `u64`: that is a real difference, so `h` (nullability
// AND the integer differ) is quiet while `k` (nullability only) is warned.
// cxx_same_size_fold_r052.k pins the R052E side.
// REQUIRES: host-linux || sysroot-x86_64-linux-gnu
struct S { var v: i32 }

fn h(n: usize, p: *S)
fn h(n: u64, p: *S?) { }

fn k(n: u64, p: *S)
fn k(n: u64, p: *S?) { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT:  'h'
// DIAG:      cxx_same_size_fold_near_miss.k:12:4: warning [SC001W]: 'k' is declared without a body
// DIAG-NEXT: fix-it:"{{.*}}":{12:17-12:19}:"*S?"
// DIAG-NEXT: cxx_same_size_fold_near_miss.k:13:4: note [SC001N]: the definition
// DIAG-NOT:  'h'
// DIAG-NOT:  error
