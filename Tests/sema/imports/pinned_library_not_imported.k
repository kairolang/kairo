// Two libraries named geo lie below the working directory, and the program imports
// one of them. A file of the other pins the module path that is looked for:
// it is passed over, and its library is no part of the build, so the name they
// share is no duplicate. A search directory in a library is no use of it either.
// Files of both in one build are a duplicate.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/pinned_library_not_imported && %kairo main.k -I near/geo/inner --type-check-only
// RUN: cd %S/inputs/pinned_library_not_imported/far && %kairo main.k -I ../near/geo/inner -I ../other/geo/inner --type-check-only
// RUN: cd %S/inputs/pinned_library_not_imported && { %kairo near/geo/shapes.k other/geo/round.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: error [R018E]: duplicate module root 'geo'
