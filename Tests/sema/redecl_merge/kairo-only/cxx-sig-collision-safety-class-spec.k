// NO ORACLE: pointer safety is a Kairo-only distinction. `class <> V<*P>`
// and `class <> V<unsafe *P>` specialize one primary at two Kairo types
// that are one C++ type `P*`, so they are one C++ class `V<P*>` defined
// twice. It is R052E at the second. A `V<*const P>` is another C++ class.
//
// EXPECT-ERROR: 14: cxx-signature-collision (pointer kinds)

struct P { var a: i32 }

class <T> V { var t: T  fn V(self, t: T) { self.t = t } }

class <> V<*P> { var q: i32  fn V(self) { self.q = 2 } }
class <> V<*const P> { var q: i32  fn V(self) { self.q = 3 } }
class <> V<unsafe *P> { var q: i32  fn V(self) { self.q = 1 } }

// --- lit wiring -----------------------------------------------------------
// Kept at the BOTTOM: the EXPECT-ERROR annotations above name absolute
// line numbers.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      cxx-sig-collision-safety-class-spec.k:14:1: error [R052E]: 'V<*P>' and 'V<unsafe *P>' are the same C++ specialization on this target
// DIAG-NEXT: cxx-sig-collision-safety-class-spec.k:12:1: note [R052N]: 'V<*P>' declared here
// DIAG-NOT:  error
