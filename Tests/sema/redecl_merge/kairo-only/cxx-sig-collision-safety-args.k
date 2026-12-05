// NO ORACLE: pointer safety is a Kairo-only distinction, at every level of
// a type: `V<*P>` and `V<unsafe *P>` are one C++ class `V<P*>`, `[*P]` and
// `[unsafe *P]` one vector of `P*`. Overloads whose parameters differ only
// there are one C++ function declared twice: R052E at the second, as for
// `f(*P)` / `f(unsafe *P)`. `V<*const P>` is another C++ class.
//
// EXPECT-ERROR: 15: cxx-signature-collision (generic record argument)
// EXPECT-ERROR: 18: cxx-signature-collision (vector element)

struct P { var a: i32 }

class <T> V { var t: T  fn V(self, t: T) { self.t = t } }

fn f(v: V<*P>) -> i32 { return 1 }
fn f(v: V<unsafe *P>) -> i32 { return 2 }

fn g(v: [*P]) -> i32 { return 1 }
fn g(v: [unsafe *P]) -> i32 { return 2 }

fn k(v: V<*P>) -> i32 { return 1 }
fn k(v: V<*const P>) -> i32 { return 2 }

// --- lit wiring -----------------------------------------------------------
// Kept at the BOTTOM: the EXPECT-ERROR annotations above name absolute
// line numbers.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      cxx-sig-collision-safety-args.k:15:1: error [R052E]: 'f(V<{{.*}}>)' and 'f(V<{{.*}}>)' have the same C++ signature
// DIAG-NEXT: cxx-sig-collision-safety-args.k:14:1: note [R052N]: 'f(V<{{.*}}>)' declared here
// DIAG-NEXT: cxx-sig-collision-safety-args.k:18:1: error [R052E]: 'g([{{.*}}])' and 'g([{{.*}}])' have the same C++ signature
// DIAG-NEXT: cxx-sig-collision-safety-args.k:17:1: note [R052N]: 'g([{{.*}}])' declared here
// DIAG-NOT:  error
