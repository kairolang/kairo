// Four objects from four `kcc -c` runs agree on the id of an error type, so a
// `catch` runs the arm of the error that was raised. The id is the tag in the
// panic result, and it also orders the set. Only app.k's run sees math.h,
// whose `::sqrt` gives the module `sqrt` another C++ name there, and the id
// does not follow that name. lib.k's functions name neither the result nor the
// set in their symbols, so a disagreement links and shows only here: each
// wrong arm sets one bit of the exit code. One run over all four files agrees
// with itself either way.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %S/inputs/panic_set_separate_runs
// RUN: %kcc -c app.k -o %t.d/app.o
// RUN: %kcc -c lib.k -o %t.d/lib.o
// RUN: %kcc -c sqrt.k -o %t.d/sqrt.o
// RUN: %kcc -c other.k -o %t.d/other.o
// RUN: %kcc %t.d/app.o %t.d/lib.o %t.d/sqrt.o %t.d/other.o -o %t.d/apart
// RUN: %t.d/apart
// RUN: %kcc app.k lib.k sqrt.k other.k -o %t.d/together
// RUN: %t.d/together
