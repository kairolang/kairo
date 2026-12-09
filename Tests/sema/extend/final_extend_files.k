// A `final extend` closes its target in every file that sees it, across
// files and modules (inputs/final_extend_files). types.k declares Point
// with a final block beside it, which travels with the type, Pair with a
// plain block, and Pin with none. lock.k, another module, closes Pin.
// user.k imports both: its plain extend and its extend-impl of Point and
// its extend of Pin are SC393E, each with a note at the final block. free.k
// imports types.k and mid.k, which imports lock.k without re-exporting it:
// lock.k is in the build but free.k does not see it, so its extend of Pin
// compiles and the members of Point's final block run. late.k writes its
// own final block over Pair and sees types.k's plain extend of it: that
// block is SC393E, reported from late.k.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/final_extend_files && { %kairo user.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=USER --implicit-check-not="error ["
// RUN: cd %S/inputs/final_extend_files && %kairo free.k -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=FREE
// RUN: cd %S/inputs/final_extend_files && { %kairo late.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LATE --implicit-check-not="error ["
// USER-DAG: user.k:3:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// USER-DAG: user.k:4:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// USER-DAG: types.k:3:1: note [SC393N]: this 'final extend' closes 'Point'
// USER-DAG: user.k:5:1: error [SC393E]: 'Pin' cannot be extended here: a 'final extend' closes it
// USER-DAG: lock.k:2:1: note [SC393N]: this 'final extend' closes 'Pin'
// FREE: 4 3 2 7
// LATE-DAG: types.k:5:1: error [SC393E]: 'Pair' cannot be extended here: a 'final extend' closes it
// LATE-DAG: late.k:3:1: note [SC393N]: this 'final extend' closes 'Pair'
