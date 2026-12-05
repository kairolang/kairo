// NO ORACLE: pointer safety is a Kairo-only distinction. `V<*P>` and
// `V<unsafe *P>` are two Kairo types and one class `V<P*>` in C++, so a
// member that extension blocks of both declare with one signature is one
// C++ member declared twice. It is R052E at the second, as for overloads
// `f(*P)` / `f(unsafe *P)`. Members with different names coexist, and each
// block's members apply only to its own pointer kind.
//
// EXPECT-ERROR: 16: cxx-signature-collision (generic blocks)
// EXPECT-ERROR: 24: cxx-signature-collision (blocks of two instances)

struct P { var a: i32 }

class <T> V { var t: T  fn V(self, t: T) { self.t = t } }

extend <X> V<unsafe *X> { fn which(self) -> i32 { return 1 } }
extend <X> V<*X> { fn which(self) -> i32 { return 2 } }

extend <X> V<unsafe *X> { fn one(self) -> i32 { return 1 } }
extend <X> V<*X> { fn two(self) -> i32 { return 2 } }

class <T> W { var t: T  fn W(self, t: T) { self.t = t } }

extend W<unsafe *P> { fn which(self) -> i32 { return 1 } }
extend W<*P> { fn which(self) -> i32 { return 2 } }

extend W<*P> { fn other(self, x: i32) -> i32 { return x } }
extend W<*const P> { fn other(self, x: i32) -> i32 { return x } }

// --- lit wiring -----------------------------------------------------------
// Kept at the BOTTOM: the EXPECT-ERROR annotations above name absolute
// line numbers.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      cxx-sig-collision-safety-extend.k:16:20: error [R052E]: 'V<{{.*}}>::which()' and 'V<{{.*}}>::which()' have the same C++ signature
// DIAG-NEXT: cxx-sig-collision-safety-extend.k:15:27: note [R052N]: 'V<{{.*}}>::which()' declared here
// DIAG-NEXT: cxx-sig-collision-safety-extend.k:24:16: error [R052E]: 'W<{{.*}}>::which()' and 'W<{{.*}}>::which()' have the same C++ signature
// DIAG-NEXT: cxx-sig-collision-safety-extend.k:23:23: note [R052N]: 'W<{{.*}}>::which()' declared here
// DIAG-NOT:  error
