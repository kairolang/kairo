// NO ORACLE: pointer safety is a Kairo-only distinction. `pick<*P>` and
// `pick<unsafe *P>` specialize one primary at two Kairo types that are one
// C++ type `P*`, so they are one C++ explicit specialization defined twice.
// It is R052E at the second. `usize` and `u64` are one C++ type on a 64-bit
// Linux target, so `pick<usize>` beside `pick<u64>` is the same error there.
//
// EXPECT-ERROR: 15: cxx-signature-collision (pointer kinds)
// EXPECT-ERROR: 18: cxx-signature-collision (usize / u64)

struct P { var a: i32 }

fn <T> pick() -> i32 { return 0 }

fn <> pick<*P>() -> i32 { return 2 }
fn <> pick<unsafe *P>() -> i32 { return 1 }

fn <> pick<usize>() -> i32 { return 3 }
fn <> pick<u64>() -> i32 { return 4 }

fn <> pick<*const P>() -> i32 { return 5 }

// --- lit wiring -----------------------------------------------------------
// Kept at the BOTTOM: the EXPECT-ERROR annotations above name absolute
// line numbers.
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      cxx-sig-collision-safety-fn-spec.k:15:1: error [R052E]: 'pick<*P>' and 'pick<unsafe *P>' are the same C++ specialization on this target
// DIAG-NEXT: cxx-sig-collision-safety-fn-spec.k:14:1: note [R052N]: 'pick<*P>' declared here
// DIAG-NEXT: cxx-sig-collision-safety-fn-spec.k:18:1: error [R052E]: 'pick<usize>' and 'pick<u64>' are the same C++ specialization on this target
// DIAG-NEXT: cxx-sig-collision-safety-fn-spec.k:17:1: note [R052N]: 'pick<usize>' declared here
// DIAG-NOT:  error
