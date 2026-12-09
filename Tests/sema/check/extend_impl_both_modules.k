// A file that imports two modules, each conforming one type to one interface
// through its own `extend X impl I` (inputs/extend_impl_both_modules: ma.k
// and mb.k), sees two implementations of one conformance: a use through a
// generic bound is SC163E, with a note at each implementation, whichever
// module is imported first. A file that sees one of them (one.k) uses it.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/extend_impl_both_modules && %kairo one.k -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=ONE
// RUN: cd %S/inputs/extend_impl_both_modules && { %kairo both.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH --implicit-check-not="error ["
// RUN: cd %S/inputs/extend_impl_both_modules && { %kairo both_rev.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=REV --implicit-check-not="error ["
// BOTH: both.k:5:{{[0-9]+}}: error [SC163E]: 'Point' conforms to 'Draw' through two implementations visible here; a conformance has one implementation
// BOTH-DAG: ma.k:2:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: {{this implementation is visible here|and so is this one}}
// BOTH-DAG: mb.k:2:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: {{this implementation is visible here|and so is this one}}
// REV: both_rev.k:5:{{[0-9]+}}: error [SC163E]: 'Point' conforms to 'Draw' through two implementations visible here; a conformance has one implementation
// REV-DAG: ma.k:2:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: {{this implementation is visible here|and so is this one}}
// REV-DAG: mb.k:2:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: {{this implementation is visible here|and so is this one}}
// ONE: 10 10
