// A file that sees both a `final extend` and another extend of the type it
// closes reports SC393E at the other block, wherever the two are written
// (inputs/final_extend_sees_both). user.k closes Point after lib.k, which it
// imports, extended it: lib.k does not see the final block; user.k sees
// both. main.k imports two sibling modules, lock.k (final) and open.k
// (plain), neither of which sees the other. Each module alone compiles,
// and alone.k, which sees no final block, runs.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/final_extend_sees_both && { %kairo user.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=USER --implicit-check-not="error ["
// RUN: cd %S/inputs/final_extend_sees_both && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MAIN --implicit-check-not="error ["
// RUN: cd %S/inputs/final_extend_sees_both && %kairo lock.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty --implicit-check-not="error ["
// RUN: cd %S/inputs/final_extend_sees_both && %kairo lib.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty --implicit-check-not="error ["
// RUN: cd %S/inputs/final_extend_sees_both && %kairo alone.k -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=ALONE
// USER-DAG: lib.k:2:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// USER-DAG: user.k:3:1: note [SC393N]: this 'final extend' closes 'Point'
// MAIN-DAG: open.k:2:1: error [SC393E]: 'Pair' cannot be extended here: a 'final extend' closes it
// MAIN-DAG: lock.k:2:1: note [SC393N]: this 'final extend' closes 'Pair'
// ALONE: 2 3 4
// QUIET-NOT: error [
