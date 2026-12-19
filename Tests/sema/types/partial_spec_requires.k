// sema/types/partial_spec_requires.k
// A partial specialization selected by its `requires` clause:
// `struct <P> X<P> requires pred` beside a primary `X` (the v3 draft's
// NullableStorage form; its pattern is the head's own parameters, so the
// parser files it as a second primary and N reclassifies it) and `struct
// <P> X<*P> requires pred`. The registry selects a partial whose pattern
// matches AND whose clause holds at the instance's arguments; the clause is
// decided from literals and the `sizeof` / `alignof` of builtins, pointers,
// plain records and arrays of them, and a conformance of one of its own parameters
// (partial_spec_bound_select.k). What it cannot decide is an error at the
// instance's first written mention. Two constrained partials with one pattern are unordered (C++
// orders them by subsumption, which Kairo does not compute): ambiguous. A
// genuine second primary is still a redefinition.
pub struct <T> Store { pub var value: T }
pub struct <P> Store<P> requires sizeof P <= 8 { pub var ptr: P }
pub struct <Q> Store<Q> { pub var q: Q }           // [redef]

pub interface Named { fn name(const self) -> i32 }
pub struct <T> Conf { pub var v: T }
pub struct <P> Conf<*P> requires P impl Named { pub var p: *P  fn Conf(self, p: *P) { self.p = p } }

pub struct <T> Big { pub var a: T  pub var b: T }
pub struct <T> Fit { pub var v: T }
pub struct <P> Fit<P> requires sizeof P <= 8 { pub var small: P }

pub struct <T> Two { pub var v: T }
pub struct <P> Two<P> requires sizeof P <= 8 { pub var a: P }
pub struct <P> Two<P> requires alignof P >= 4 { pub var b: P }

fn main() -> i32 {
    var s = Store<i32> { ptr: 1 }       // the partial: its field
    var f = Fit<Big<i64>> { v: Big<i64> { a: 1, b: 2 } }
    var t = Two<i64> { v: 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// A redefinition (N) stops Sema after T, so the remaining cases are asked
// of a copy without it.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=REDEF --implicit-check-not=error
// REDEF: partial_spec_requires.k:16:5: error [R029E]: redefinition of 'Store'
// RUN: sed -e 's|.*// \[redef\]$||' %s > %t.k
// RUN: { %kairo %t.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// DIAG: :32:13: error [SC158E]: cannot decide whether a partial specialization of 'Fit' applies to these arguments
// DIAG-NEXT: :24:5: note [SC158N]: its 'requires' clause reads the 'sizeof' or 'alignof' of a type whose layout is not known here: a C++ type, a generic instance that is not zero-sized, or a class with a base
// DIAG: :33:13: error [SC157E]: ambiguous partial specializations of 'Two' for these arguments
// DIAG-NEXT: :27:5: note [SC157N]: matches this partial specialization
// DIAG-NEXT: :28:5: note [SC157N]: and this one, and neither is more specialized than the other
