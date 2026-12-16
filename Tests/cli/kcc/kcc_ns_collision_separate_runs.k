// Two separate `kcc -c` runs agree on the C++ name of a module that is named
// like a C global (`sqrt.k`): the module's own object and its importer's
// object link, and the program exits 42 (helper's 40 + 2).
//
// Waits for Kairo's own name mangling. A module's linkage name has to depend
// on the module alone, whatever headers a run happens to see. Today the
// importer's run includes math.h, which declares `::sqrt`, so it spells the
// module `sqrt_`; the module's own run has no such header and spells it
// `sqrt`, and the link fails with an undefined symbol `sqrt_::helper()`.
// One `kcc` run over both files agrees with itself and links.
//
// XFAIL: *
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -c %S/inputs/ns_collision_separate_runs/sqrt.k -o %t.d/sqrt.o
// RUN: %kcc -c %S/inputs/ns_collision_separate_runs/app.k -o %t.d/app.o
// RUN: %kcc %t.d/app.o %t.d/sqrt.o -o %t.d/app
// RUN: %t.d/app; test $? -eq 42
