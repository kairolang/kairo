// Every import of a cycle is on a reported cycle, also an import of a file the
// scan had already finished: in inputs/import_cycle/finished, a.k imports b.k
// and c.k, b.k imports a.k, and c.k imports b.k. The scan meets b.k's import
// of a.k with a.k still open (a.k -> b.k -> a.k); c.k's import of b.k finds b.k
// done, so a.k -> c.k -> b.k -> a.k is a second cycle, reported at a.k's
// import of c.k. -fno-import-cycles makes each an error.

// RUN: cd %S/inputs/import_cycle/finished && { %kairo a.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=WARN --implicit-check-not="error [" --implicit-check-not="warning ["
// WARN: b.k:1:1: warning [R058W]: import cycle: a.k -> b.k -> a.k; a cycle hinders maintainability: no module on it can be read, built or tested without the others
// WARN-NEXT: a.k:1:1: note [I900N]: 'a.k' imports 'b.k' here
// WARN-NEXT: b.k:1:1: note [I900N]: 'b.k' imports 'a.k' here
// WARN-NEXT: note [I900N]: move the declarations the modules share into a third module that each of them imports
// WARN-NEXT: a.k:2:1: warning [R058W]: import cycle: c.k -> b.k -> a.k -> c.k; a cycle hinders maintainability: no module on it can be read, built or tested without the others
// WARN-NEXT: c.k:1:1: note [I900N]: 'c.k' imports 'b.k' here
// WARN-NEXT: b.k:1:1: note [I900N]: 'b.k' imports 'a.k' here
// WARN-NEXT: a.k:2:1: note [I900N]: 'a.k' imports 'c.k' here
// WARN-NEXT: note [I900N]: move the declarations the modules share into a third module that each of them imports

// RUN: cd %S/inputs/import_cycle/finished && { %kairo a.k --type-check-only -fno-import-cycles 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not="warning ["
// ERR: b.k:1:1: error [R058E]: import cycle: a.k -> b.k -> a.k; import cycles are disabled (-fno-import-cycles)
// ERR: a.k:2:1: error [R058E]: import cycle: c.k -> b.k -> a.k -> c.k; import cycles are disabled (-fno-import-cycles)

// A compile still succeeds with the warnings, and -w silences both.
// RUN: cd %S/inputs/import_cycle/finished && %kairo a.k -w --type-check-only 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: import cycle
